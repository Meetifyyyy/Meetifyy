import 'dart:ui';

/// Preset activity cover media hosted on Cloudflare R2 (`presetMedia.js` + `ambientColor.js`).
class ActivityPresetMedia {
  const ActivityPresetMedia({
    required this.id,
    required this.title,
    required this.theme,
    required this.url,
    required this.previewUrl,
    required this.isGif,
    this.tags = const <String>[],
  });

  final String id;
  final String title;
  final String theme;
  final String url;
  final String previewUrl;
  final bool isGif;
  final List<String> tags;
}

const List<String> activityCoverColors = <String>[
  '#2563eb',
  '#7c3aed',
  '#db2777',
  '#dc2626',
  '#ea580c',
  '#ca8a04',
  '#16a34a',
  '#0d9488',
  '#0284c7',
  '#4f46e5',
];

const List<String> defaultActivityCoverPool = <String>[
  'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-party-img-party-1.webp',
  'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-party-img-party-2.webp',
  'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-party-img-party-3.webp',
  'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-party-img-party-4.webp',
  'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-party-img-party-5.webp',
  'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-party-img-party-6.webp',
];

const List<ActivityPresetMedia> presetActivityImages = <ActivityPresetMedia>[
  ActivityPresetMedia(id: 'img-party-1', title: 'Party Festival Crowd', theme: 'Party', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-party-img-party-1.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-party-img-party-1.webp', isGif: false, tags: <String>['party', 'celebration', 'festival', 'concert', 'crowd', 'lights', 'nightlife']),
  ActivityPresetMedia(id: 'img-party-2', title: 'Nightclub Dance Lights', theme: 'Party', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-party-img-party-2.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-party-img-party-2.webp', isGif: false, tags: <String>['party', 'dance', 'club', 'dj', 'music', 'night', 'fun']),
  ActivityPresetMedia(id: 'img-party-3', title: 'Celebration Confetti & Cheers', theme: 'Party', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-party-img-party-3.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-party-img-party-3.webp', isGif: false, tags: <String>['party', 'celebration', 'confetti', 'cheers', 'event', 'gather']),
  ActivityPresetMedia(id: 'img-party-4', title: 'Social Rooftop Gathering', theme: 'Party', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-party-img-party-4.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-party-img-party-4.webp', isGif: false, tags: <String>['party', 'rooftop', 'friends', 'drinks', 'social', 'hangout', 'evening']),
  ActivityPresetMedia(id: 'img-party-5', title: 'Live Music & Concert Stage', theme: 'Party', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-party-img-party-5.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-party-img-party-5.webp', isGif: false, tags: <String>['party', 'concert', 'music', 'band', 'stage', 'live', 'cheer']),
  ActivityPresetMedia(id: 'img-party-6', title: 'Birthday & Sparkler Toast', theme: 'Party', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-party-img-party-6.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-party-img-party-6.webp', isGif: false, tags: <String>['party', 'birthday', 'sparkler', 'toast', 'celebrate', 'night']),
  ActivityPresetMedia(id: 'img-adv-1', title: 'Mountain Summit Vista', theme: 'Adventure', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-adventure-img-adv-1.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-adventure-img-adv-1.webp', isGif: false, tags: <String>['adventure', 'mountain', 'summit', 'hiking', 'nature', 'view', 'explore']),
  ActivityPresetMedia(id: 'img-adv-2', title: 'Forest Hiking Trail', theme: 'Adventure', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-adventure-img-adv-2.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-adventure-img-adv-2.webp', isGif: false, tags: <String>['adventure', 'trail', 'forest', 'trees', 'hiking', 'outdoors', 'trek']),
  ActivityPresetMedia(id: 'img-adv-3', title: 'Campfire Under Starlit Sky', theme: 'Adventure', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-adventure-img-adv-3.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-adventure-img-adv-3.webp', isGif: false, tags: <String>['adventure', 'camping', 'campfire', 'bonfire', 'stars', 'night', 'wilderness']),
  ActivityPresetMedia(id: 'img-adv-4', title: 'Scenic Road Trip Drive', theme: 'Adventure', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-adventure-img-adv-4.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-adventure-img-adv-4.webp', isGif: false, tags: <String>['adventure', 'roadtrip', 'travel', 'drive', 'scenic', 'journey', 'mountains']),
  ActivityPresetMedia(id: 'img-adv-5', title: 'Mountain Lake Kayak', theme: 'Adventure', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-adventure-img-adv-5.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-adventure-img-adv-5.webp', isGif: false, tags: <String>['adventure', 'kayak', 'lake', 'water', 'paddle', 'nature', 'mountains']),
  ActivityPresetMedia(id: 'img-adv-6', title: 'Backpacker Exploring Canyon', theme: 'Adventure', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-adventure-img-adv-6.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-adventure-img-adv-6.webp', isGif: false, tags: <String>['adventure', 'backpacker', 'canyon', 'explore', 'travel', 'hike', 'wild']),
  ActivityPresetMedia(id: 'img-study-1', title: 'Quiet Library Bookstacks', theme: 'Study', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-study-img-study-1.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-study-img-study-1.webp', isGif: false, tags: <String>['study', 'library', 'books', 'reading', 'quiet', 'learning', 'campus']),
  ActivityPresetMedia(id: 'img-study-2', title: 'Study Desk with Notes & Laptop', theme: 'Study', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-study-img-study-2.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-study-img-study-2.webp', isGif: false, tags: <String>['study', 'desk', 'laptop', 'notes', 'notebook', 'focus', 'homework']),
  ActivityPresetMedia(id: 'img-study-3', title: 'Group Study Collaboration', theme: 'Study', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-study-img-study-3.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-study-img-study-3.webp', isGif: false, tags: <String>['study', 'group', 'students', 'college', 'collaboration', 'workshop', 'learning']),
  ActivityPresetMedia(id: 'img-study-4', title: 'University Grand Study Hall', theme: 'Study', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-study-img-study-4.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-study-img-study-4.webp', isGif: false, tags: <String>['study', 'university', 'hall', 'campus', 'academic', 'college', 'exam']),
  ActivityPresetMedia(id: 'img-study-5', title: 'Open Textbook & Highlighter', theme: 'Study', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-study-img-study-5.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-study-img-study-5.webp', isGif: false, tags: <String>['study', 'textbook', 'reading', 'highlight', 'revision', 'exam', 'notes']),
  ActivityPresetMedia(id: 'img-study-6', title: 'Cozy Study Corner by Window', theme: 'Study', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-study-img-study-6.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-study-img-study-6.webp', isGif: false, tags: <String>['study', 'cozy', 'window', 'desk', 'read', 'focus', 'stationery']),
  ActivityPresetMedia(id: 'img-coffee-1', title: 'Artisan Latte Art', theme: 'Coffee', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-coffee-img-coffee-1.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-coffee-img-coffee-1.webp', isGif: false, tags: <String>['coffee', 'latte', 'latteart', 'cup', 'cafe', 'espresso', 'warm']),
  ActivityPresetMedia(id: 'img-coffee-2', title: 'Cozy Cafe Window Table', theme: 'Coffee', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-coffee-img-coffee-2.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-coffee-img-coffee-2.webp', isGif: false, tags: <String>['coffee', 'cafe', 'cozy', 'table', 'morning', 'chill', 'chat']),
  ActivityPresetMedia(id: 'img-coffee-3', title: 'Barista Pour-Over Brew', theme: 'Coffee', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-coffee-img-coffee-3.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-coffee-img-coffee-3.webp', isGif: false, tags: <String>['coffee', 'barista', 'pourover', 'brew', 'specialty', 'cafe', 'roast']),
  ActivityPresetMedia(id: 'img-coffee-4', title: 'Morning Coffee with Croissant', theme: 'Coffee', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-coffee-img-coffee-4.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-coffee-img-coffee-4.webp', isGif: false, tags: <String>['coffee', 'croissant', 'bakery', 'morning', 'breakfast', 'cappuccino']),
  ActivityPresetMedia(id: 'img-coffee-5', title: 'Refreshing Iced Coffee', theme: 'Coffee', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-coffee-img-coffee-5.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-coffee-img-coffee-5.webp', isGif: false, tags: <String>['coffee', 'icedcoffee', 'coldbrew', 'summer', 'glass', 'drink', 'cafe']),
  ActivityPresetMedia(id: 'img-coffee-6', title: 'Coffee Date & Conversation', theme: 'Coffee', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-coffee-img-coffee-6.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-coffee-img-coffee-6.webp', isGif: false, tags: <String>['coffee', 'friends', 'meetup', 'date', 'conversation', 'cups', 'together']),
  ActivityPresetMedia(id: 'img-walk-1', title: 'Sunlit Park Pathway', theme: 'Walk', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-walk-img-walk-1.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-walk-img-walk-1.webp', isGif: false, tags: <String>['walk', 'park', 'nature', 'trees', 'sunlight', 'path', 'morning', 'fresh']),
  ActivityPresetMedia(id: 'img-walk-2', title: 'Golden Hour City Stroll', theme: 'Walk', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-walk-img-walk-2.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-walk-img-walk-2.webp', isGif: false, tags: <String>['walk', 'city', 'goldenhour', 'sunset', 'stroll', 'urban', 'evening']),
  ActivityPresetMedia(id: 'img-walk-3', title: 'Walking Dog in the Green Park', theme: 'Walk', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-walk-img-walk-3.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-walk-img-walk-3.webp', isGif: false, tags: <String>['walk', 'dog', 'pet', 'park', 'grass', 'fun', 'happy', 'outside']),
  ActivityPresetMedia(id: 'img-walk-4', title: 'Autumn Foliage Trail', theme: 'Walk', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-walk-img-walk-4.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-walk-img-walk-4.webp', isGif: false, tags: <String>['walk', 'autumn', 'fall', 'foliage', 'leaves', 'forest', 'trail', 'stroll']),
  ActivityPresetMedia(id: 'img-walk-5', title: 'Waterfront Promenade Breeze', theme: 'Walk', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-walk-img-walk-5.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-walk-img-walk-5.webp', isGif: false, tags: <String>['walk', 'waterfront', 'ocean', 'promenade', 'breeze', 'coastal', 'view']),
  ActivityPresetMedia(id: 'img-walk-6', title: 'Friends Walking Together', theme: 'Walk', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-walk-img-walk-6.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-walk-img-walk-6.webp', isGif: false, tags: <String>['walk', 'friends', 'together', 'outdoors', 'chat', 'fun', 'stroll']),
  ActivityPresetMedia(id: 'img-code-1', title: 'Developer Code Editor Screen', theme: 'Coding', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-coding-img-code-1.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-coding-img-code-1.webp', isGif: false, tags: <String>['coding', 'code', 'developer', 'programming', 'software', 'tech', 'editor']),
  ActivityPresetMedia(id: 'img-code-2', title: 'Multi-Monitor Developer Setup', theme: 'Coding', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-coding-img-code-2.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-coding-img-code-2.webp', isGif: false, tags: <String>['coding', 'workspace', 'monitors', 'desk', 'setup', 'tech', 'engineer']),
  ActivityPresetMedia(id: 'img-code-3', title: 'Hackathon Team Sprint', theme: 'Coding', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-coding-img-code-3.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-coding-img-code-3.webp', isGif: false, tags: <String>['coding', 'hackathon', 'team', 'sprint', 'collaborate', 'tech', 'builders']),
  ActivityPresetMedia(id: 'img-code-4', title: 'Dark Mode Terminal & Scripts', theme: 'Coding', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-coding-img-code-4.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-coding-img-code-4.webp', isGif: false, tags: <String>['coding', 'terminal', 'darkmode', 'bash', 'scripts', 'cli', 'devtools']),
  ActivityPresetMedia(id: 'img-code-5', title: 'Web Design & Frontend Development', theme: 'Coding', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-coding-img-code-5.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-coding-img-code-5.webp', isGif: false, tags: <String>['coding', 'frontend', 'ui', 'ux', 'web', 'javascript', 'react', 'design']),
  ActivityPresetMedia(id: 'img-code-6', title: 'Tech Meetup & Code Workshop', theme: 'Coding', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/images/preset-image-coding-img-code-6.webp', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/thumbnails/preset-image-coding-img-code-6.webp', isGif: false, tags: <String>['coding', 'meetup', 'workshop', 'learning', 'presentation', 'tech', 'community']),
];

const List<ActivityPresetMedia> presetActivityGifs = <ActivityPresetMedia>[
  ActivityPresetMedia(id: 'gif-party-1', title: 'Party Dance Celebration', theme: 'Party', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-party-gif-party-1.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-party-gif-party-1.webp', isGif: true, tags: <String>['party', 'dance', 'celebrate', 'fun', 'happy', 'club', 'groove']),
  ActivityPresetMedia(id: 'gif-party-2', title: 'Confetti Explosion Joy', theme: 'Party', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-party-gif-party-2.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-party-gif-party-2.webp', isGif: true, tags: <String>['party', 'confetti', 'yay', 'celebration', 'cheers', 'victory']),
  ActivityPresetMedia(id: 'gif-party-3', title: 'Toast Cheers Glasses', theme: 'Party', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-party-gif-party-3.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-party-gif-party-3.webp', isGif: true, tags: <String>['party', 'toast', 'cheers', 'drinks', 'celebration', 'friends']),
  ActivityPresetMedia(id: 'gif-party-4', title: 'Dancing Animal Groove', theme: 'Party', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-party-gif-party-4.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-party-gif-party-4.webp', isGif: true, tags: <String>['party', 'dance', 'groove', 'cute', 'funny', 'music']),
  ActivityPresetMedia(id: 'gif-party-5', title: 'High Five Celebration', theme: 'Party', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-party-gif-party-5.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-party-gif-party-5.webp', isGif: true, tags: <String>['party', 'highfive', 'celebrate', 'friends', 'awesome', 'team']),
  ActivityPresetMedia(id: 'gif-party-6', title: 'Disco Ball Glowing', theme: 'Party', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-party-gif-party-6.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-party-gif-party-6.webp', isGif: true, tags: <String>['party', 'discoball', 'lights', 'disco', 'dance', 'nightclub']),
  ActivityPresetMedia(id: 'gif-party-7', title: 'Excited Jumping Crowd', theme: 'Party', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-party-gif-party-7.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-party-gif-party-7.webp', isGif: true, tags: <String>['party', 'crowd', 'excited', 'jumping', 'concert', 'festival']),
  ActivityPresetMedia(id: 'gif-party-8', title: 'Happy Dance Vibes', theme: 'Party', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-party-gif-party-8.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-party-gif-party-8.webp', isGif: true, tags: <String>['party', 'happydance', 'vibe', 'fun', 'groove', 'happy']),
  ActivityPresetMedia(id: 'gif-adv-1', title: 'Hiking Up Mountain Trail', theme: 'Adventure', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-adventure-gif-adv-1.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-adventure-gif-adv-1.webp', isGif: true, tags: <String>['adventure', 'hiking', 'mountain', 'trail', 'trek', 'nature', 'climb']),
  ActivityPresetMedia(id: 'gif-adv-2', title: 'Campfire Night Flame', theme: 'Adventure', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-adventure-gif-adv-2.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-adventure-gif-adv-2.webp', isGif: true, tags: <String>['adventure', 'campfire', 'bonfire', 'camping', 'warmth', 'night', 'flame']),
  ActivityPresetMedia(id: 'gif-adv-3', title: 'Road Trip Window Wind', theme: 'Adventure', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-adventure-gif-adv-3.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-adventure-gif-adv-3.webp', isGif: true, tags: <String>['adventure', 'roadtrip', 'car', 'travel', 'journey', 'wind', 'drive']),
  ActivityPresetMedia(id: 'gif-adv-4', title: 'Exploring Nature Scenic', theme: 'Adventure', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-adventure-gif-adv-4.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-adventure-gif-adv-4.webp', isGif: true, tags: <String>['adventure', 'explore', 'nature', 'forest', 'wander', 'outdoors']),
  ActivityPresetMedia(id: 'gif-adv-5', title: 'Summit Top Celebration', theme: 'Adventure', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-adventure-gif-adv-5.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-adventure-gif-adv-5.webp', isGif: true, tags: <String>['adventure', 'summit', 'peak', 'celebrate', 'victory', 'mountains']),
  ActivityPresetMedia(id: 'gif-adv-6', title: 'Kayaking on Water', theme: 'Adventure', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-adventure-gif-adv-6.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-adventure-gif-adv-6.webp', isGif: true, tags: <String>['adventure', 'kayak', 'paddle', 'river', 'lake', 'water', 'active']),
  ActivityPresetMedia(id: 'gif-adv-7', title: 'Tent Camping Stars', theme: 'Adventure', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-adventure-gif-adv-7.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-adventure-gif-adv-7.webp', isGif: true, tags: <String>['adventure', 'tent', 'camping', 'stars', 'night', 'sky', 'relax']),
  ActivityPresetMedia(id: 'gif-adv-8', title: 'Wanderlust Explorer Wave', theme: 'Adventure', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-adventure-gif-adv-8.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-adventure-gif-adv-8.webp', isGif: true, tags: <String>['adventure', 'travel', 'wanderlust', 'backpacker', 'wave', 'explore']),
  ActivityPresetMedia(id: 'gif-study-1', title: 'Focus Typing & Studying', theme: 'Study', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-study-gif-study-1.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-study-gif-study-1.webp', isGif: true, tags: <String>['study', 'focus', 'typing', 'learning', 'laptop', 'work', 'hard']),
  ActivityPresetMedia(id: 'gif-study-2', title: 'Flipping Book Pages Fast', theme: 'Study', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-study-gif-study-2.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-study-gif-study-2.webp', isGif: true, tags: <String>['study', 'book', 'pages', 'reading', 'library', 'research']),
  ActivityPresetMedia(id: 'gif-study-3', title: 'Student Writing Notes', theme: 'Study', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-study-gif-study-3.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-study-gif-study-3.webp', isGif: true, tags: <String>['study', 'writing', 'notes', 'pen', 'paper', 'homework', 'exam']),
  ActivityPresetMedia(id: 'gif-study-4', title: 'Studying Cat with Glasses', theme: 'Study', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-study-gif-study-4.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-study-gif-study-4.webp', isGif: true, tags: <String>['study', 'cat', 'cute', 'glasses', 'reading', 'smart', 'focus']),
  ActivityPresetMedia(id: 'gif-study-5', title: 'Late Night Exam Prep', theme: 'Study', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-study-gif-study-5.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-study-gif-study-5.webp', isGif: true, tags: <String>['study', 'latenight', 'exam', 'cramming', 'coffee', 'college']),
  ActivityPresetMedia(id: 'gif-study-6', title: 'Eureka Lightbulb Moment', theme: 'Study', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-study-gif-study-6.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-study-gif-study-6.webp', isGif: true, tags: <String>['study', 'idea', 'eureka', 'lightbulb', 'understood', 'smart']),
  ActivityPresetMedia(id: 'gif-study-7', title: 'Organizing Workspace Notes', theme: 'Study', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-study-gif-study-7.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-study-gif-study-7.webp', isGif: true, tags: <String>['study', 'organize', 'workspace', 'planner', 'productive', 'stationery']),
  ActivityPresetMedia(id: 'gif-study-8', title: 'Thumbs Up Study Complete', theme: 'Study', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-study-gif-study-8.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-study-gif-study-8.webp', isGif: true, tags: <String>['study', 'thumbsup', 'done', 'passed', 'success', 'goodjob']),
  ActivityPresetMedia(id: 'gif-coffee-1', title: 'Pouring Hot Latte Art', theme: 'Coffee', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-coffee-gif-coffee-1.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-coffee-gif-coffee-1.webp', isGif: true, tags: <String>['coffee', 'latteart', 'pour', 'milk', 'barista', 'espresso', 'warm']),
  ActivityPresetMedia(id: 'gif-coffee-2', title: 'Steaming Coffee Mug Morning', theme: 'Coffee', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-coffee-gif-coffee-2.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-coffee-gif-coffee-2.webp', isGif: true, tags: <String>['coffee', 'steam', 'morning', 'mug', 'cozy', 'warm', 'wake']),
  ActivityPresetMedia(id: 'gif-coffee-3', title: 'Sipping Delicious Coffee', theme: 'Coffee', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-coffee-gif-coffee-3.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-coffee-gif-coffee-3.webp', isGif: true, tags: <String>['coffee', 'sip', 'drink', 'tasty', 'relax', 'cafe', 'cozy']),
  ActivityPresetMedia(id: 'gif-coffee-4', title: 'Espresso Machine Pulling Shot', theme: 'Coffee', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-coffee-gif-coffee-4.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-coffee-gif-coffee-4.webp', isGif: true, tags: <String>['coffee', 'espresso', 'shot', 'crema', 'barista', 'brewing']),
  ActivityPresetMedia(id: 'gif-coffee-5', title: 'Coffee Mug Toast Cheers', theme: 'Coffee', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-coffee-gif-coffee-5.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-coffee-gif-coffee-5.webp', isGif: true, tags: <String>['coffee', 'cheers', 'toast', 'mugs', 'friends', 'morning']),
  ActivityPresetMedia(id: 'gif-coffee-6', title: 'Iced Coffee Swirl with Ice', theme: 'Coffee', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-coffee-gif-coffee-6.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-coffee-gif-coffee-6.webp', isGif: true, tags: <String>['coffee', 'icedcoffee', 'ice', 'straw', 'coldbrew', 'swirl']),
  ActivityPresetMedia(id: 'gif-coffee-7', title: 'Cozy Rain & Coffee Vibe', theme: 'Coffee', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-coffee-gif-coffee-7.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-coffee-gif-coffee-7.webp', isGif: true, tags: <String>['coffee', 'rain', 'cozy', 'window', 'aesthetic', 'chill', 'peaceful']),
  ActivityPresetMedia(id: 'gif-coffee-8', title: 'Dancing Coffee Cup Animated', theme: 'Coffee', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-coffee-gif-coffee-8.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-coffee-gif-coffee-8.webp', isGif: true, tags: <String>['coffee', 'cup', 'dancing', 'cute', 'cartoon', 'energy']),
  ActivityPresetMedia(id: 'gif-walk-1', title: 'Peaceful Morning Park Walk', theme: 'Walk', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-walk-gif-walk-1.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-walk-gif-walk-1.webp', isGif: true, tags: <String>['walk', 'park', 'peaceful', 'morning', 'trees', 'nature', 'stroll']),
  ActivityPresetMedia(id: 'gif-walk-2', title: 'Strolling City Street Morning', theme: 'Walk', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-walk-gif-walk-2.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-walk-gif-walk-2.webp', isGif: true, tags: <String>['walk', 'city', 'stroll', 'morning', 'steps', 'urban', 'walking']),
  ActivityPresetMedia(id: 'gif-walk-3', title: 'Walking Shoes Steps Loop', theme: 'Walk', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-walk-gif-walk-3.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-walk-gif-walk-3.webp', isGif: true, tags: <String>['walk', 'shoes', 'sneakers', 'steps', 'movement', 'pace']),
  ActivityPresetMedia(id: 'gif-walk-4', title: 'Nature Stroll in Forest Path', theme: 'Walk', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-walk-gif-walk-4.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-walk-gif-walk-4.webp', isGif: true, tags: <String>['walk', 'nature', 'forest', 'trees', 'peaceful', 'path', 'relax']),
  ActivityPresetMedia(id: 'gif-walk-5', title: 'Sunset Beach Walk', theme: 'Walk', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-walk-gif-walk-5.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-walk-gif-walk-5.webp', isGif: true, tags: <String>['walk', 'beach', 'sunset', 'sand', 'waves', 'evening', 'ocean']),
  ActivityPresetMedia(id: 'gif-walk-6', title: 'Cat Strut Stroll', theme: 'Walk', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-walk-gif-walk-6.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-walk-gif-walk-6.webp', isGif: true, tags: <String>['walk', 'cat', 'strut', 'cute', 'funny', 'paws', 'walking']),
  ActivityPresetMedia(id: 'gif-walk-7', title: 'Jogging and Walking in Sunny Park', theme: 'Walk', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-walk-gif-walk-7.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-walk-gif-walk-7.webp', isGif: true, tags: <String>['walk', 'jog', 'park', 'fitness', 'sunny', 'exercise', 'outdoor']),
  ActivityPresetMedia(id: 'gif-code-1', title: 'Fast Keyboard Typing Code', theme: 'Coding', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-coding-gif-code-1.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-coding-gif-code-1.webp', isGif: true, tags: <String>['coding', 'typing', 'fast', 'keyboard', 'hacker', 'developer', 'code']),
  ActivityPresetMedia(id: 'gif-code-2', title: 'Matrix Digital Rain Code', theme: 'Coding', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-coding-gif-code-2.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-coding-gif-code-2.webp', isGif: true, tags: <String>['coding', 'matrix', 'green', 'rain', 'cyberspace', 'hacker', 'tech']),
  ActivityPresetMedia(id: 'gif-code-3', title: 'Cat Typing on Laptop', theme: 'Coding', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-coding-gif-code-3.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-coding-gif-code-3.webp', isGif: true, tags: <String>['coding', 'cat', 'bongo', 'laptop', 'developer', 'cute', 'programmer']),
  ActivityPresetMedia(id: 'gif-code-4', title: 'Code Works Victory Celebration', theme: 'Coding', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-coding-gif-code-4.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-coding-gif-code-4.webp', isGif: true, tags: <String>['coding', 'success', 'works', 'celebrate', 'victory', 'deploy', 'fixed']),
  ActivityPresetMedia(id: 'gif-code-5', title: 'Terminal Code Scrolling', theme: 'Coding', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-coding-gif-code-5.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-coding-gif-code-5.webp', isGif: true, tags: <String>['coding', 'terminal', 'scrolling', 'cli', 'scripts', 'bash', 'output']),
  ActivityPresetMedia(id: 'gif-code-6', title: 'Debugging Puzzled Developer', theme: 'Coding', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-coding-gif-code-6.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-coding-gif-code-6.webp', isGif: true, tags: <String>['coding', 'debugging', 'thinking', 'puzzle', 'bug', 'software', 'why']),
  ActivityPresetMedia(id: 'gif-code-7', title: 'Deploy Button Rocket Launch', theme: 'Coding', url: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/gifs/preset-gif-coding-gif-code-7.gif', previewUrl: 'https://pub-8cd64731b2bc47deb8a54acbbbfa9c4b.r2.dev/presets/posters/preset-gif-coding-gif-code-7.webp', isGif: true, tags: <String>['coding', 'deploy', 'rocket', 'launch', 'production', 'shipped', 'tech']),
];

const Map<String, Color> _presetAmbientMap = <String, Color>{
  'img-party-1': Color.fromARGB(255, 147, 51, 234),
  'img-party-2': Color.fromARGB(255, 219, 39, 119),
  'img-party-3': Color.fromARGB(255, 234, 88, 12),
  'img-party-4': Color.fromARGB(255, 124, 58, 237),
  'img-party-5': Color.fromARGB(255, 99, 102, 241),
  'img-party-6': Color.fromARGB(255, 225, 29, 72),
  'img-adv-1': Color.fromARGB(255, 14, 165, 233),
  'img-adv-2': Color.fromARGB(255, 16, 185, 129),
  'img-adv-3': Color.fromARGB(255, 245, 158, 11),
  'img-adv-4': Color.fromARGB(255, 217, 119, 6),
  'img-adv-5': Color.fromARGB(255, 6, 182, 212),
  'img-adv-6': Color.fromARGB(255, 59, 130, 246),
  'img-study-1': Color.fromARGB(255, 180, 83, 9),
  'img-study-2': Color.fromARGB(255, 79, 70, 229),
  'img-study-3': Color.fromARGB(255, 99, 102, 241),
  'img-study-4': Color.fromARGB(255, 34, 197, 94),
  'img-study-5': Color.fromARGB(255, 59, 130, 246),
  'img-study-6': Color.fromARGB(255, 217, 119, 6),
  'img-coffee-1': Color.fromARGB(255, 217, 119, 6),
  'img-coffee-2': Color.fromARGB(255, 180, 83, 9),
  'img-coffee-3': Color.fromARGB(255, 161, 98, 7),
  'img-coffee-4': Color.fromARGB(255, 194, 65, 12),
  'img-coffee-5': Color.fromARGB(255, 245, 158, 11),
  'img-coffee-6': Color.fromARGB(255, 180, 83, 9),
  'img-walk-1': Color.fromARGB(255, 34, 197, 94),
  'img-walk-2': Color.fromARGB(255, 234, 88, 12),
  'img-walk-3': Color.fromARGB(255, 99, 102, 241),
  'img-walk-4': Color.fromARGB(255, 244, 63, 94),
  'img-walk-5': Color.fromARGB(255, 16, 185, 129),
  'img-walk-6': Color.fromARGB(255, 14, 165, 233),
  'img-code-1': Color.fromARGB(255, 6, 182, 212),
  'img-code-2': Color.fromARGB(255, 124, 58, 237),
  'img-code-3': Color.fromARGB(255, 59, 130, 246),
  'img-code-4': Color.fromARGB(255, 16, 185, 129),
  'img-code-5': Color.fromARGB(255, 217, 119, 6),
  'img-code-6': Color.fromARGB(255, 236, 72, 153),
};

const List<Color> _harmoniousAmbientPalette = <Color>[
  Color.fromARGB(255, 124, 58, 237),
  Color.fromARGB(255, 37, 99, 235),
  Color.fromARGB(255, 16, 185, 129),
  Color.fromARGB(255, 217, 119, 6),
  Color.fromARGB(255, 225, 29, 72),
  Color.fromARGB(255, 6, 182, 212),
  Color.fromARGB(255, 192, 38, 211),
  Color.fromARGB(255, 79, 70, 229),
];

/// Synchronous zero-network ambient tint resolver (`ambientColor.js`).
Color resolveActivityAmbientColor({String? coverImage, String? coverColor}) {
  final hex = coverColor?.trim() ?? '';
  final img = coverImage?.trim() ?? '';
  if (img.isEmpty && hex.isNotEmpty) {
    final parsed = _parseHex(hex);
    if (parsed != null) return parsed;
  }
  if (img.isEmpty) return const Color.fromARGB(255, 37, 99, 235);
  final lower = img.toLowerCase();
  for (final entry in _presetAmbientMap.entries) {
    if (lower.contains(entry.key)) return entry.value;
  }
  if (lower.contains('party')) return const Color.fromARGB(255, 168, 85, 247);
  if (lower.contains('adventure') || lower.contains('adv')) {
    return const Color.fromARGB(255, 16, 185, 129);
  }
  if (lower.contains('study')) return const Color.fromARGB(255, 79, 70, 229);
  if (lower.contains('coffee')) return const Color.fromARGB(255, 217, 119, 6);
  if (lower.contains('walk')) return const Color.fromARGB(255, 34, 197, 94);
  if (lower.contains('coding') || lower.contains('code')) {
    return const Color.fromARGB(255, 6, 182, 212);
  }
  var hash = 0;
  for (var i = 0; i < img.length; i++) {
    hash = ((hash << 5) - hash + img.codeUnitAt(i)).toSigned(32);
  }
  return _harmoniousAmbientPalette[hash.abs() % _harmoniousAmbientPalette.length];
}

Color? _parseHex(String raw) {
  final clean = raw.startsWith('#') ? raw.substring(1) : raw;
  if (clean.length != 6) return null;
  final value = int.tryParse(clean, radix: 16);
  return value == null ? null : Color(0xFF000000 | value);
}

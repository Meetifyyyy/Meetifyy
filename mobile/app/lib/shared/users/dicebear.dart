import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show immutable;

/// DiceBear Avatar Generation Utility (`shared/utils/dicebear.js`).
const String defaultDicebearBaseUrl = 'https://api.dicebear.com/10.x';

const List<String> supportedDicebearStyles = <String>[
  'adventurer',
  'adventurer-neutral',
  'critters',
  'big-smile',
  'fun-emoji',
  'voxel-art',
];

const Map<String, String> dicebearStyleLabels = <String, String>{
  'adventurer': 'Adventurer',
  'adventurer-neutral': 'Adventurer Neutral',
  'critters': 'Critters',
  'big-smile': 'Big Smile',
  'fun-emoji': 'Fun Emoji',
  'voxel-art': 'Voxel Art',
};

const List<String> dicebearBgPalette = <String>[
  'b6e3f4',
  'c0aede',
  'd1d4f9',
  'ffd5dc',
  'ffdfbf',
  'c5e1a5',
  'ffe082',
  '80deea',
  'f48fb1',
  'ce93d8',
  'a7c5eb',
  'fce38a',
];

const List<String> _seedNames = <String>[
  'Felix', 'Aneka', 'Jack', 'Precious', 'Luna', 'Milo', 'Leo', 'Zoe', 'Oliver',
  'Maya', 'Jasper', 'Chloe', 'Sam', 'Ruby', 'Nico', 'Kira', 'Finn', 'Cleo',
  'Toby', 'Nova', 'Oscar', 'Bella', 'Charlie', 'Daisy', 'Max', 'Lily', 'Alex',
  'Emma', 'Kai', 'Mia', 'Lucas', 'Stella', 'Ethan', 'Sophie', 'Noah', 'Ava',
  'Aiden', 'Harper', 'Liam', 'Ella', 'Mason', 'Aria', 'Logan', 'Ellie', 'Elijah',
];

@immutable
class DicebearAvatar {
  const DicebearAvatar({
    required this.id,
    required this.style,
    required this.styleLabel,
    required this.seed,
    required this.backgroundColor,
    required this.url,
  });

  final String id;
  final String style;
  final String styleLabel;
  final String seed;
  final String backgroundColor;
  final String url;

  @override
  bool operator ==(Object other) => other is DicebearAvatar && other.url == url;

  @override
  int get hashCode => url.hashCode;
}

/// Deterministic 32-bit string hash matching `hashString` in `dicebear.js`.
int hashDicebearSeed(String? value) {
  if (value == null || value.isEmpty) return 0;
  var hash = 0;
  for (var i = 0; i < value.length; i++) {
    hash = ((hash << 5) - hash + value.codeUnitAt(i)).toSigned(32);
  }
  return hash.abs();
}

final Map<String, String> _urlCache = HashMap<String, String>();

/// Generates a cache-friendly DiceBear SVG avatar URL.
String getDiceBearAvatar({
  String? style,
  String? seed,
  String? backgroundColor,
  Map<String, String> options = const <String, String>{},
  String baseUrl = defaultDicebearBaseUrl,
}) {
  final chosenStyle = supportedDicebearStyles.contains(style) ? style! : supportedDicebearStyles.first;
  final chosenSeed = (seed != null && seed.trim().isNotEmpty) ? seed.trim() : 'Felix';
  final chosenBg = (backgroundColor != null && backgroundColor.isNotEmpty)
      ? backgroundColor
      : dicebearBgPalette[hashDicebearSeed(chosenSeed) % dicebearBgPalette.length];

  final cacheKey = '$baseUrl:$chosenStyle:$chosenSeed:$chosenBg:${options.entries.map((e) => '${e.key}=${e.value}').join('&')}';
  final cached = _urlCache[cacheKey];
  if (cached != null) return cached;

  final params = <String, String>{
    'seed': chosenSeed,
    'backgroundColor': chosenBg,
    ...options,
  };
  final base = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
  final uri = Uri.parse('$base/$chosenStyle/svg').replace(queryParameters: params);
  final built = uri.toString();
  _urlCache[cacheKey] = built;
  return built;
}

/// Generates a deterministic, stable avatar URL for a seed/user key.
String getDeterministicUserAvatar(
  String? userOrSeed, {
  String preferredStyle = 'adventurer',
  String baseUrl = defaultDicebearBaseUrl,
}) {
  final seed = (userOrSeed != null && userOrSeed.trim().isNotEmpty) ? userOrSeed.trim() : 'User';
  final style = supportedDicebearStyles.contains(preferredStyle)
      ? preferredStyle
      : supportedDicebearStyles[hashDicebearSeed(seed) % supportedDicebearStyles.length];
  final bg = dicebearBgPalette[hashDicebearSeed(seed) % dicebearBgPalette.length];
  return getDiceBearAvatar(style: style, seed: seed, backgroundColor: bg, baseUrl: baseUrl);
}

List<T> _shuffled<T>(List<T> source, math.Random random) {
  final copy = List<T>.of(source);
  for (var i = copy.length - 1; i > 0; i--) {
    final j = random.nextInt(i + 1);
    final tmp = copy[i];
    copy[i] = copy[j];
    copy[j] = tmp;
  }
  return copy;
}

String _randomTag(math.Random random) {
  const chars = '0123456789abcdefghijklmnopqrstuvwxyz';
  final buf = StringBuffer();
  for (var i = 0; i < 4; i++) {
    buf.write(chars[random.nextInt(chars.length)]);
  }
  return buf.toString();
}

/// Generates a random quick-bar set of [count] avatars across distinct styles.
List<DicebearAvatar> generateRandomAvatarSet({
  int count = 5,
  math.Random? random,
  String baseUrl = defaultDicebearBaseUrl,
}) {
  final rng = random ?? math.Random();
  final styles = _shuffled(supportedDicebearStyles, rng);
  final seeds = _shuffled(_seedNames, rng);
  final bgs = _shuffled(dicebearBgPalette, rng);

  final out = <DicebearAvatar>[];
  final used = <String>{};
  for (var i = 0; i < count; i++) {
    final style = styles[i % styles.length];
    final baseSeed = seeds[i % seeds.length];
    var uniqueSeed = '$baseSeed-${_randomTag(rng)}';
    while (!used.add(uniqueSeed)) {
      uniqueSeed = '$baseSeed-${_randomTag(rng)}';
    }
    final bg = bgs[i % bgs.length];
    final url = getDiceBearAvatar(style: style, seed: uniqueSeed, backgroundColor: bg, baseUrl: baseUrl);
    out.add(DicebearAvatar(
      id: 'avatar-$i-$uniqueSeed',
      style: style,
      styleLabel: dicebearStyleLabels[style] ?? style,
      seed: uniqueSeed,
      backgroundColor: bg,
      url: url,
    ));
  }
  return out;
}

/// Generates [count] avatars in a single category/style.
List<DicebearAvatar> generateCategoryAvatars(
  String style, {
  int count = 20,
  math.Random? random,
  String baseUrl = defaultDicebearBaseUrl,
}) {
  final rng = random ?? math.Random();
  final target = supportedDicebearStyles.contains(style) ? style : supportedDicebearStyles.first;
  final seeds = _shuffled(_seedNames, rng);
  final bgs = _shuffled(dicebearBgPalette, rng);
  final out = <DicebearAvatar>[];

  for (var i = 0; i < count; i++) {
    final baseSeed = seeds[i % seeds.length];
    final uniqueSeed = '$baseSeed-${target.substring(0, 3)}-${_randomTag(rng)}';
    final bg = bgs[i % bgs.length];
    final url = getDiceBearAvatar(style: target, seed: uniqueSeed, backgroundColor: bg, baseUrl: baseUrl);
    out.add(DicebearAvatar(
      id: 'cat-$target-$i-$uniqueSeed',
      style: target,
      styleLabel: dicebearStyleLabels[target] ?? target,
      seed: uniqueSeed,
      backgroundColor: bg,
      url: url,
    ));
  }
  return out;
}

/// Generates a shuffled mixed collection across all 6 styles (`countPerStyle * 6`).
List<DicebearAvatar> generateAvatarCollection({
  int countPerStyle = 8,
  math.Random? random,
  String baseUrl = defaultDicebearBaseUrl,
}) {
  final rng = random ?? math.Random();
  final seeds = _shuffled(_seedNames, rng);
  final bgs = _shuffled(dicebearBgPalette, rng);
  final out = <DicebearAvatar>[];
  var seedIdx = 0;
  var bgIdx = 0;

  for (final style in supportedDicebearStyles) {
    for (var i = 0; i < countPerStyle; i++) {
      final baseSeed = seeds[seedIdx % seeds.length];
      seedIdx++;
      final uniqueSeed = '$baseSeed-${style.substring(0, 3)}-${_randomTag(rng)}';
      final bg = bgs[bgIdx % bgs.length];
      bgIdx++;
      final url = getDiceBearAvatar(style: style, seed: uniqueSeed, backgroundColor: bg, baseUrl: baseUrl);
      out.add(DicebearAvatar(
        id: 'all-$style-$i-$uniqueSeed',
        style: style,
        styleLabel: dicebearStyleLabels[style] ?? style,
        seed: uniqueSeed,
        backgroundColor: bg,
        url: url,
      ));
    }
  }
  return _shuffled(out, rng);
}

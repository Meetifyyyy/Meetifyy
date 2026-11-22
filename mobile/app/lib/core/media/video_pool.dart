import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Priority levels for media playback (`shared/utils/playbackPriority.js`).
abstract final class PlaybackPriority {
  /// A video playing inline in the feed.
  static const int feed = 0;

  /// A voice note the user started deliberately.
  static const int voice = 5;

  /// The fullscreen media viewer.
  static const int viewer = 10;
}

/// Handle registered with [FeedVideoRegistry] so higher-priority media or
/// another feed video can pause it.
class PlaybackHandle {
  const PlaybackHandle({
    required this.isPlaying,
    required this.pause,
    this.priority = PlaybackPriority.feed,
  });

  final bool Function() isPlaying;
  final VoidCallback pause;
  final int priority;
}

/// Global coordinator enforcing a single-active-video policy across the app
/// (`shared/utils/feedVideoRegistry.js` — Spike S5).
class FeedVideoRegistry extends ChangeNotifier {
  final _entries = <String, PlaybackHandle>{};
  String? _activeId;

  String? get activeId => _activeId;

  /// Registers [handle] under [id] and returns a deregister callback.
  VoidCallback register(String id, PlaybackHandle handle) {
    _entries[id] = handle;
    return () => deregister(id);
  }

  void deregister(String id) {
    _entries.remove(id);
    if (_activeId == id) {
      _activeId = null;
      notifyListeners();
    }
  }

  /// Requests permission to play [id]. Pauses any active player of lower or
  /// equal priority; refuses (and pauses [id] if already playing) when a
  /// higher-priority player is active.
  bool requestPlay(String id) {
    final entry = _entries[id];
    if (entry == null) return true;

    final currentId = _activeId;
    final current = currentId != null ? _entries[currentId] : null;
    if (current != null && currentId != id) {
      final currentPlaying = current.isPlaying();
      if (currentPlaying && current.priority > entry.priority) {
        if (entry.isPlaying()) entry.pause();
        return false;
      }
      if (currentPlaying) current.pause();
    }

    if (_activeId != id) {
      _activeId = id;
      notifyListeners();
    }
    return true;
  }

  /// Notifies the registry that [id] paused voluntarily.
  void notifyPause(String id) {
    if (_activeId == id) {
      _activeId = null;
      notifyListeners();
    }
  }

  /// Pauses every registered player with `priority < belowPriority`.
  void pauseAll({int belowPriority = 999999}) {
    var changed = false;
    for (final entry in _entries.entries.toList()) {
      if (entry.value.priority < belowPriority) {
        if (entry.value.isPlaying()) entry.value.pause();
        if (_activeId == entry.key) {
          _activeId = null;
          changed = true;
        }
      }
    }
    if (changed) notifyListeners();
  }
}

final feedVideoRegistryProvider = Provider<FeedVideoRegistry>((ref) {
  final registry = FeedVideoRegistry();
  ref.onDispose(registry.dispose);
  return registry;
});

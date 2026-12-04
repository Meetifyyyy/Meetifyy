import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

enum BannerPriority {
  normal(Duration(milliseconds: 3500)),
  message(Duration(milliseconds: 4500)),
  important(Duration(milliseconds: 6000));

  const BannerPriority(this.duration);
  final Duration duration;
}

enum BannerVariant { person, activity }

enum BannerPhase { hidden, open, leaving }

@immutable
class BannerItem {
  const BannerItem({
    required this.id,
    required this.key,
    required this.title,
    required this.body,
    required this.onOpen,
    this.groupKey,
    this.variant = BannerVariant.person,
    this.avatar,
    this.actor,
    this.activityDate,
    this.isGroup = false,
    this.priority = BannerPriority.normal,
    this.customDuration,
    this.sticky = false,
    this.relevantPath,
    this.count = 1,
    this.revision = 0,
  });

  final String id;
  final String key;
  final String? groupKey;
  final BannerVariant variant;
  final String? avatar;
  final String title;
  final String? actor;
  final String body;
  final String? activityDate;
  final bool isGroup;
  final BannerPriority priority;
  final Duration? customDuration;
  final bool sticky;
  final String? relevantPath;
  final VoidCallback onOpen;
  final int count;
  final int revision;

  Duration get effectiveDuration => customDuration ?? priority.duration;

  BannerItem copyWith({
    String? title,
    String? actor,
    String? body,
    String? avatar,
    String? activityDate,
    String? relevantPath,
    VoidCallback? onOpen,
    BannerPriority? priority,
    Duration? customDuration,
    bool? sticky,
    int? count,
    int? revision,
  }) =>
      BannerItem(
        id: id,
        key: key,
        groupKey: groupKey,
        variant: variant,
        avatar: avatar ?? this.avatar,
        title: title ?? this.title,
        actor: actor ?? this.actor,
        body: body ?? this.body,
        activityDate: activityDate ?? this.activityDate,
        isGroup: isGroup,
        priority: priority ?? this.priority,
        customDuration: customDuration ?? this.customDuration,
        sticky: sticky ?? this.sticky,
        relevantPath: relevantPath ?? this.relevantPath,
        onOpen: onOpen ?? this.onOpen,
        count: count ?? this.count,
        revision: revision ?? this.revision,
      );
}

@immutable
class BannerState {
  const BannerState({
    this.phase = BannerPhase.hidden,
    this.visible = const <BannerItem>[],
    this.queued = const <BannerItem>[],
    this.paused = false,
  });

  final BannerPhase phase;
  final List<BannerItem> visible;
  final List<BannerItem> queued;
  final bool paused;

  bool get isIdle => phase == BannerPhase.hidden && visible.isEmpty;

  BannerState copyWith({
    BannerPhase? phase,
    List<BannerItem>? visible,
    List<BannerItem>? queued,
    bool? paused,
  }) =>
      BannerState(
        phase: phase ?? this.phase,
        visible: visible ?? this.visible,
        queued: queued ?? this.queued,
        paused: paused ?? this.paused,
      );
}

class _ActiveTimer {
  _ActiveTimer({required this.remainingMs});

  int remainingMs;
  DateTime? startedAt;
  Timer? timer;
}

final bannerControllerProvider =
    NotifierProvider<BannerController, BannerState>(BannerController.new);

/// Queueing, grouping, pause/resume, and auto-dismiss controller for
/// [NotificationBanner] (`shared/notifications/banner/bannerStore.js`).
class BannerController extends Notifier<BannerState> {
  static const int maxVisible = 3;
  static const int maxQueued = 12;
  static const int seenLimit = 100;
  static const int minResumeMs = 1200;

  final ListQueue<String> _seen = ListQueue<String>();
  final Set<String> _seenSet = <String>{};
  final Set<String> _pauseReasons = <String>{};
  final Set<String> _holdReasons = <String>{};
  final Map<String, _ActiveTimer> _timers = <String, _ActiveTimer>{};
  int _nextRevision = 1;

  @override
  BannerState build() {
    ref.onDispose(_disposeAllTimers);
    return const BannerState();
  }

  void _disposeAllTimers() {
    for (final entry in _timers.values) {
      entry.timer?.cancel();
    }
    _timers.clear();
  }

  bool _recordSeen(String id) {
    if (_seenSet.contains(id)) return false;
    _seen.addLast(id);
    _seenSet.add(id);
    while (_seen.length > seenLimit) {
      _seenSet.remove(_seen.removeFirst());
    }
    return true;
  }

  /// Adds an alert, dedupes by [item.id], updates in-place on [item.groupKey],
  /// and queues beyond [maxVisible].
  void notify(BannerItem incoming) {
    if (incoming.id.isNotEmpty && !_recordSeen(incoming.id)) return;

    final gk = incoming.groupKey;
    if (gk != null && gk.isNotEmpty) {
      final vIdx = state.visible.indexWhere((e) => e.groupKey == gk);
      if (vIdx >= 0) {
        final existing = state.visible[vIdx];
        final updated = existing.copyWith(
          title: incoming.title,
          actor: incoming.actor,
          body: incoming.body,
          avatar: incoming.avatar,
          activityDate: incoming.activityDate,
          relevantPath: incoming.relevantPath,
          onOpen: incoming.onOpen,
          priority: incoming.priority,
          customDuration: incoming.customDuration,
          sticky: incoming.sticky,
          count: existing.count + 1,
          revision: _nextRevision++,
        );
        final nextVisible = List<BannerItem>.from(state.visible);
        nextVisible[vIdx] = updated;
        final interruptLeaving = state.phase == BannerPhase.leaving;
        state = state.copyWith(
          visible: List.unmodifiable(nextVisible),
          phase: interruptLeaving ? BannerPhase.open : state.phase,
        );
        if (!updated.sticky) {
          _resetTimer(updated.key, updated.effectiveDuration.inMilliseconds);
        }
        return;
      }
      final qIdx = state.queued.indexWhere((e) => e.groupKey == gk);
      if (qIdx >= 0) {
        final existing = state.queued[qIdx];
        final updated = existing.copyWith(
          title: incoming.title,
          actor: incoming.actor,
          body: incoming.body,
          avatar: incoming.avatar,
          activityDate: incoming.activityDate,
          relevantPath: incoming.relevantPath,
          onOpen: incoming.onOpen,
          priority: incoming.priority,
          customDuration: incoming.customDuration,
          sticky: incoming.sticky,
          count: existing.count + 1,
          revision: _nextRevision++,
        );
        final nextQueued = List<BannerItem>.from(state.queued);
        nextQueued[qIdx] = updated;
        state = state.copyWith(queued: List.unmodifiable(nextQueued));
        return;
      }
    }

    final item = BannerItem(
      id: incoming.id,
      key: incoming.key.isNotEmpty ? incoming.key : incoming.id,
      groupKey: incoming.groupKey,
      variant: incoming.variant,
      avatar: incoming.avatar,
      title: incoming.title,
      actor: incoming.actor,
      body: incoming.body,
      activityDate: incoming.activityDate,
      isGroup: incoming.isGroup,
      priority: incoming.priority,
      customDuration: incoming.customDuration,
      sticky: incoming.sticky,
      relevantPath: incoming.relevantPath,
      onOpen: incoming.onOpen,
      count: incoming.count,
      revision: _nextRevision++,
    );

    if (state.phase == BannerPhase.leaving) {
      if (_holdReasons.isNotEmpty) {
        final nextQueued = List<BannerItem>.from(state.queued)..insert(0, item);
        if (nextQueued.length > maxQueued) {
          nextQueued.removeRange(maxQueued, nextQueued.length);
        }
        state = state.copyWith(queued: List.unmodifiable(nextQueued));
        return;
      }
      state = state.copyWith(
        visible: List<BannerItem>.unmodifiable([item]),
        phase: BannerPhase.open,
      );
      if (!item.sticky) {
        _startTimer(item.key, item.effectiveDuration.inMilliseconds);
      }
      return;
    }

    if ((_holdReasons.isEmpty || state.visible.isEmpty) &&
        state.visible.length < maxVisible) {
      final nextVisible = List<BannerItem>.unmodifiable([item, ...state.visible]);
      state = state.copyWith(visible: nextVisible, phase: BannerPhase.open);
      if (!item.sticky) {
        _startTimer(item.key, item.effectiveDuration.inMilliseconds);
      }
      return;
    }

    final nextQueued = List<BannerItem>.from(state.queued)..add(item);
    while (nextQueued.length > maxQueued) {
      nextQueued.removeAt(0);
    }
    state = state.copyWith(queued: List.unmodifiable(nextQueued));
  }

  /// Dismisses one item by [key]; the last one leaves with its card.
  void dismiss(String key) {
    _cancelTimer(key);
    final nextVisible = [
      for (final item in state.visible)
        if (item.key != key) item,
    ];
    if (nextVisible.length == state.visible.length) {
      final nextQueued = [
        for (final item in state.queued)
          if (item.key != key) item,
      ];
      if (nextQueued.length != state.queued.length) {
        state = state.copyWith(queued: List.unmodifiable(nextQueued));
      }
      return;
    }

    if (nextVisible.isEmpty && state.queued.isEmpty) {
      // Kept in `visible` while the card leaves; `finish()` clears it.
      state = state.copyWith(phase: BannerPhase.leaving);
      return;
    }

    state = state.copyWith(visible: List.unmodifiable(nextVisible));
    _promoteQueued();
  }

  /// Removes immediately: it was swiped off the screen.
  void dismissNow(String key) {
    _cancelTimer(key);
    final nextVisible = [
      for (final item in state.visible)
        if (item.key != key) item,
    ];
    if (nextVisible.isEmpty && state.queued.isEmpty) {
      finish();
      return;
    }
    state = state.copyWith(
      visible: List.unmodifiable(nextVisible),
      phase: nextVisible.isEmpty ? BannerPhase.hidden : state.phase,
    );
    _promoteQueued();
  }

  static String _stripPath(String raw) {
    final hashIdx = raw.indexOf('#');
    final noHash = hashIdx >= 0 ? raw.substring(0, hashIdx) : raw;
    final queryIdx = noHash.indexOf('?');
    final noQuery = queryIdx >= 0 ? noHash.substring(0, queryIdx) : noHash;
    return noQuery.trim();
  }

  static String? _chatConvIdFromPath(String path) {
    final segs = [
      for (final s in path.split('/'))
        if (s.isNotEmpty) s,
    ];
    if (segs.length < 2) return null;
    if (segs[0] != 'messages' && segs[0] != 'inbox') return null;
    return segs.last;
  }

  /// Removes any visible or queued items matching [pathname].
  void dismissForPath(String pathname) {
    final normalized = _stripPath(pathname);
    if (normalized.isEmpty) return;
    final currentChatId = _chatConvIdFromPath(normalized);

    bool matches(BannerItem item) {
      final rawRel = item.relevantPath;
      if (rawRel == null || rawRel.isEmpty) return false;
      final rel = _stripPath(rawRel);
      if (rel.isEmpty) return false;
      if (normalized.startsWith(rel)) return true;
      final relChatId = _chatConvIdFromPath(rel);
      return currentChatId != null &&
          relChatId != null &&
          currentChatId == relChatId;
    }

    final remainingQueued = [
      for (final item in state.queued)
        if (!matches(item)) item,
    ];
    final toDismiss = [
      for (final item in state.visible)
        if (matches(item)) item.key,
    ];
    if (remainingQueued.length != state.queued.length) {
      state = state.copyWith(queued: List.unmodifiable(remainingQueued));
    }
    for (final k in toDismiss) {
      dismiss(k);
    }
  }

  /// Finalizes leaving → hidden and promotes any newly queued notifications.
  void finish() {
    _disposeAllTimers();
    if (state.queued.isNotEmpty) {
      final promoted = <BannerItem>[];
      final rest = List<BannerItem>.from(state.queued);
      while (promoted.length < maxVisible && rest.isNotEmpty) {
        promoted.insert(0, rest.removeAt(0));
      }
      state = state.copyWith(
        phase: BannerPhase.open,
        visible: List.unmodifiable(promoted),
        queued: List.unmodifiable(rest),
      );
      for (final item in promoted) {
        if (!item.sticky) {
          _startTimer(item.key, item.effectiveDuration.inMilliseconds);
        }
      }
      return;
    }
    state = const BannerState();
  }

  void pause(String reason) {
    if (!_pauseReasons.add(reason)) return;
    if (_pauseReasons.length == 1) {
      final now = DateTime.now();
      for (final active in _timers.values) {
        active.timer?.cancel();
        active.timer = null;
        if (active.startedAt != null) {
          final elapsed = now.difference(active.startedAt!).inMilliseconds;
          active.remainingMs = math.max(0, active.remainingMs - elapsed);
          active.startedAt = null;
        }
      }
      state = state.copyWith(paused: true);
    }
  }

  void resume(String reason) {
    if (!_pauseReasons.remove(reason) || _pauseReasons.isNotEmpty) return;
    state = state.copyWith(paused: false);
    for (final entry in _timers.entries.toList()) {
      final ms = math.max(minResumeMs, entry.value.remainingMs);
      _scheduleActiveTimer(entry.key, entry.value, ms);
    }
  }

  void hold(String reason) {
    _holdReasons.add(reason);
  }

  void release(String reason) {
    if (_holdReasons.remove(reason) && _holdReasons.isEmpty) {
      _promoteQueued();
    }
  }

  void clear() {
    _disposeAllTimers();
    _pauseReasons.clear();
    _holdReasons.clear();
    state = const BannerState();
  }

  void _promoteQueued() {
    if (_holdReasons.isNotEmpty ||
        state.queued.isEmpty ||
        state.visible.length >= maxVisible) {
      return;
    }
    final nextVisible = List<BannerItem>.from(state.visible);
    final nextQueued = List<BannerItem>.from(state.queued);
    final promoted = <BannerItem>[];
    while (nextVisible.length < maxVisible && nextQueued.isNotEmpty) {
      final item = nextQueued.removeAt(0);
      nextVisible.insert(0, item);
      promoted.add(item);
    }
    state = state.copyWith(
      visible: List.unmodifiable(nextVisible),
      queued: List.unmodifiable(nextQueued),
      phase: BannerPhase.open,
    );
    for (final item in promoted) {
      if (!item.sticky) {
        _startTimer(item.key, item.effectiveDuration.inMilliseconds);
      }
    }
  }

  void _startTimer(String key, int durationMs) {
    if (_timers.containsKey(key)) return;
    final active = _ActiveTimer(remainingMs: durationMs);
    _timers[key] = active;
    if (_pauseReasons.isEmpty) {
      _scheduleActiveTimer(key, active, durationMs);
    }
  }

  void _resetTimer(String key, int durationMs) {
    _cancelTimer(key);
    _startTimer(key, durationMs);
  }

  void _scheduleActiveTimer(String key, _ActiveTimer active, int durationMs) {
    active.timer?.cancel();
    active.remainingMs = durationMs;
    active.startedAt = DateTime.now();
    active.timer = Timer(Duration(milliseconds: durationMs), () {
      _timers.remove(key);
      if (ref.mounted) dismiss(key);
    });
  }

  void _cancelTimer(String key) {
    final active = _timers.remove(key);
    active?.timer?.cancel();
  }
}

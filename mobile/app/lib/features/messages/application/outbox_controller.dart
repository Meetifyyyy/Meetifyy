import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_realtime/meetifyy_realtime.dart';

import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/realtime/realtime_service.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/storage/messages_store.dart';
import '../domain/send_failure.dart';

/// Result returned by an [OutboxSendFn] attempt.
sealed class OutboxSendResult {
  const OutboxSendResult();
}

final class OutboxSendOk extends OutboxSendResult {
  const OutboxSendOk([this.message]);
  final ChatMessage? message;
}

final class OutboxSendFailed extends OutboxSendResult {
  const OutboxSendFailed({this.failure, this.offline = false});
  final Object? failure;
  final bool offline;
}

/// Terminal delivery outcome broadcast by [OutboxController].
sealed class OutboxOutcome {
  const OutboxOutcome(this.entry);
  final OutboxEntry entry;
}

final class OutboxSentOutcome extends OutboxOutcome {
  const OutboxSentOutcome(super.entry, this.serverMessage);
  final ChatMessage? serverMessage;
}

final class OutboxFailedOutcome extends OutboxOutcome {
  const OutboxFailedOutcome(super.entry, this.classified);
  final ClassifiedSendFailure classified;
}

typedef OutboxSendFn = Future<OutboxSendResult> Function(OutboxEntry entry);

/// Overridable test seam for sending an outbox entry. Null uses live socket + REST.
final outboxSendOverrideProvider = Provider<OutboxSendFn?>((ref) => null);

/// Overridable millisecond clock for deterministic backoff/age tests.
final outboxClockProvider = Provider<int Function()>(
  (ref) => () => DateTime.now().millisecondsSinceEpoch,
);

/// Computes exponential retry delay matching `outbox.js` (`2s * 2^(attempts-1)` capped at `5m`).
Duration outboxRetryDelay(int attempts) {
  final shift = math.max(0, attempts - 1).clamp(0, 10);
  final ms = math.min(
    OutboxController.retryMaxMs,
    OutboxController.retryBaseMs * (1 << shift),
  );
  return Duration(milliseconds: ms);
}

/// Container-scoped broadcast bus for [OutboxOutcome] so Riverpod 3 [Notifier]
/// rebuilds never permanently close the stream controller.
final outboxOutcomeBusProvider = Provider<StreamController<OutboxOutcome>>((ref) {
  final controller = StreamController<OutboxOutcome>.broadcast();
  ref.onDispose(() => unawaited(controller.close()));
  return controller;
});

final outboxControllerProvider =
    NotifierProvider<OutboxController, Map<String, List<String>>>(
  OutboxController.new,
);

/// Per-conversation FIFO durable outgoing queue (`outbox.js` + `outboxClient.js`).
class OutboxController extends Notifier<Map<String, List<String>>> {
  static const int maxAttempts = 8;
  static const int maxAgeMs = 24 * 60 * 60 * 1000;
  static const int failedKeepMs = 7 * 24 * 60 * 60 * 1000;
  static const int retryBaseMs = 2000;
  static const int retryMaxMs = 5 * 60 * 1000;
  static const int flushErrorRetryMs = 30 * 1000;
  static const int inFlightExpiryMs = 60 * 1000;
  static const int sendWatchdogMs = 45 * 1000;
  static const Duration socketAckTimeout = Duration(seconds: 5);
  static const int socketDistrustMs = 60 * 1000;

  final _inFlight = <String, int>{};
  final _soft = <String, ({int attempts, int nextAttemptAtMs})>{};
  final _pendingByConv = <String, List<String>>{};

  Future<void>? _flushing;
  bool _flushAgain = false;
  bool _wakeAgain = false;
  Timer? _timer;
  int _timerAtMs = 0;
  String? _loadedForUserId;
  int _lastAckTimeoutAtMs = 0;
  bool _disposed = false;

  StreamController<OutboxOutcome> get _outcomes =>
      ref.read(outboxOutcomeBusProvider);

  Stream<OutboxOutcome> get outcomes => _outcomes.stream;

  OutboxStore get _store => ref.read(outboxStoreProvider);
  int Function() get _now => ref.read(outboxClockProvider);
  String? get _userId => ref.read(sessionControllerProvider).user?.id;

  @override
  Map<String, List<String>> build() {
    _disposed = false;
    final userId = ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    if (_loadedForUserId != null && _loadedForUserId != userId) {
      _clearMemoryMaps();
    }

    ref.listen<bool>(onlineProvider, (prev, online) {
      if (prev == false && online) {
        unawaited(flush(now: true));
      }
    });

    final realtime = ref.watch(realtimeProvider);
    if (realtime != null) {
      final sub = realtime.lifecycle.listen((event) {
        if (event is SocketConnected) {
          noteSocketConnected();
          unawaited(flush(now: true));
        }
      });
      ref.onDispose(() => unawaited(sub.cancel()));
    }

    ref.onDispose(() {
      _disposed = true;
      _timer?.cancel();
      _timer = null;
      _timerAtMs = 0;
    });

    if (userId != null && userId.isNotEmpty) {
      unawaited(Future.microtask(flush));
    }

    return const <String, List<String>>{};
  }

  void noteSocketConnected() {
    _lastAckTimeoutAtMs = 0;
  }

  bool get _socketDistrusted =>
      _lastAckTimeoutAtMs > 0 && (_now() - _lastAckTimeoutAtMs) < socketDistrustMs;

  bool hasPending(String orderKey) => _pendingByConv[orderKey]?.isNotEmpty ?? false;

  Future<bool> has(String clientId) async {
    final userId = _userId;
    if (userId == null || userId.isEmpty) return false;
    final entries = await _store.all(userId);
    return entries.any((e) => e.clientId == clientId);
  }

  /// Records [entry] durably and triggers an ordered flush.
  Future<({bool persisted, bool settled})> enqueue(
    OutboxEntry entry, {
    int? expectedEpoch,
  }) async {
    try {
      await _loadPending(entry.userId);
    } on Object {
      // Best-effort ordering if storage read fails.
    }
    final key = entry.orderKey.isNotEmpty ? entry.orderKey : entry.conversationId;
    final older = (_pendingByConv[key] ?? const <String>[])
        .where((id) => id != entry.clientId)
        .toList();
    final epoch = expectedEpoch ?? _store.epoch;
    final persisted = await _store.put(
      entry.copyWith(attempts: 0, nextAttemptAtMs: 0),
      expectedEpoch: epoch,
    );
    if (!persisted) {
      await _deliverUnsaved(entry, epoch, blocked: older.isNotEmpty);
      return (persisted: false, settled: true);
    }
    _track(entry);
    unawaited(flush());
    return (persisted: true, settled: false);
  }

  /// Tap-to-retry a failed outbox entry using its original `clientId`.
  Future<bool> retry(String clientId) async {
    final epoch = _store.epoch;
    final userId = _userId;
    if (userId == null || userId.isEmpty) return false;
    final entries = await _store.all(userId);
    OutboxEntry? entry;
    for (final e in entries) {
      if (e.clientId == clientId) {
        entry = e;
        break;
      }
    }
    if (entry == null) return false;
    _soft.remove(clientId);
    final stored = await _store.put(
      entry.copyWith(
        failed: false,
        clearFailedAt: true,
        clearFailReason: true,
        attempts: 0,
        nextAttemptAtMs: 0,
      ),
      expectedEpoch: epoch,
    );
    if (epoch != _store.epoch || !stored) return false;
    await flush(now: true);
    return true;
  }

  /// Flushes all pending entries (`now: true` ignores existing backoff timers).
  Future<void> flush({bool now = false}) {
    if (now) _wakeAgain = true;
    if (_flushing != null) {
      _flushAgain = true;
      return _flushing!;
    }
    _flushing = _flushLoop();
    return _flushing!;
  }

  Future<void> _flushLoop() async {
    try {
      do {
        _flushAgain = false;
        final ignoreBackoff = _wakeAgain;
        _wakeAgain = false;
        await _runFlush(ignoreBackoff: ignoreBackoff);
      } while (_flushAgain && !_disposed);
    } on Object {
      if (_pendingByConv.isNotEmpty && !_disposed) {
        _scheduleFlush(const Duration(milliseconds: flushErrorRetryMs));
      }
    } finally {
      _flushing = null;
    }
  }

  Future<void> _loadPending(String userId) async {
    if (userId.isEmpty || _loadedForUserId == userId) return;
    final entries = await _store.all(userId);
    for (final e in entries) {
      if (!e.failed) _track(e);
    }
    _loadedForUserId = userId;
  }

  void _track(OutboxEntry entry) {
    final key = entry.orderKey.isNotEmpty ? entry.orderKey : entry.conversationId;
    final list = List<String>.of(_pendingByConv[key] ?? const <String>[]);
    if (!list.contains(entry.clientId)) {
      list.add(entry.clientId);
      _pendingByConv[key] = list;
      _emitPendingState();
    }
  }

  void _untrack(OutboxEntry entry) {
    final key = entry.orderKey.isNotEmpty ? entry.orderKey : entry.conversationId;
    final existing = _pendingByConv[key];
    if (existing == null) return;
    final list = existing.where((id) => id != entry.clientId).toList();
    if (list.isEmpty) {
      _pendingByConv.remove(key);
    } else {
      _pendingByConv[key] = list;
    }
    _emitPendingState();
  }

  void _emitPendingState() {
    if (_disposed || !ref.mounted) return;
    state = Map<String, List<String>>.unmodifiable({
      for (final e in _pendingByConv.entries) e.key: List<String>.unmodifiable(e.value),
    });
  }

  bool _isInFlight(String clientId) {
    final since = _inFlight[clientId];
    if (since == null) return false;
    if (_now() - since > inFlightExpiryMs) {
      _inFlight.remove(clientId);
      return false;
    }
    return true;
  }

  void _scheduleFlush(Duration delay) {
    if (_disposed) return;
    final safeDelayMs = math.max(0, delay.inMilliseconds);
    final targetAt = _now() + safeDelayMs;
    if (_timer != null && _timerAtMs > 0 && _timerAtMs <= targetAt) return;
    _timer?.cancel();
    _timerAtMs = targetAt;
    _timer = Timer(Duration(milliseconds: safeDelayMs), () {
      _timer = null;
      _timerAtMs = 0;
      if (!_disposed) unawaited(flush());
    });
  }

  Future<OutboxSendResult> _sendWithWatchdog(OutboxEntry entry) async {
    final override = ref.read(outboxSendOverrideProvider);
    final future = override != null ? override(entry) : _defaultSend(entry);
    try {
      return await future.timeout(
        const Duration(milliseconds: sendWatchdogMs),
        onTimeout: () => const OutboxSendFailed(
          failure: TimeoutFailure(),
        ),
      );
    } on Object catch (error) {
      return OutboxSendFailed(failure: error);
    }
  }

  Future<OutboxSendResult> _defaultSend(OutboxEntry entry) async {
    if (!ref.read(onlineProvider)) {
      return const OutboxSendFailed(offline: true);
    }
    final realtime = ref.read(realtimeProvider);
    if (realtime != null && realtime.connected && !_socketDistrusted) {
      try {
        final payload = entry.input.toJson(includeConversationId: true);
        final ackArgs = await realtime.emitWithAck(
          'message:send',
          [payload],
          socketAckTimeout,
        );
        final ack = ackArgs.isNotEmpty ? ackArgs.first : null;
        if (ack is Map) {
          final status = ack['status']?.toString().toLowerCase();
          if (status == 'ok') {
            _lastAckTimeoutAtMs = 0;
            final msgRaw = ack['message'];
            final msg = JsonReader.mapOrNull(msgRaw) != null
                ? ChatMessage.fromJson(msgRaw)
                : null;
            return OutboxSendOk(msg);
          }
          return OutboxSendFailed(failure: ack);
        }
      } on SocketAckFailure {
        _lastAckTimeoutAtMs = _now();
        if (!ref.read(onlineProvider)) {
          return const OutboxSendFailed(offline: true);
        }
        return _sendOverRest(entry);
      } on Object catch (err) {
        return OutboxSendFailed(failure: err);
      }
    }
    if (!ref.read(onlineProvider)) {
      return const OutboxSendFailed(offline: true);
    }
    return _sendOverRest(entry);
  }

  Future<OutboxSendResult> _sendOverRest(OutboxEntry entry) async {
    try {
      final api = ref.read(apiProvider);
      final msg = await api.messages.sendMessage(entry.conversationId, entry.input);
      return OutboxSendOk(msg);
    } on Object catch (err) {
      return OutboxSendFailed(failure: err);
    }
  }

  Future<String> _settle(
    OutboxEntry entry, {
    required bool ok,
    ChatMessage? serverMessage,
    Object? failure,
    required int epoch,
  }) async {
    if (epoch != _store.epoch || _disposed) return 'stale';
    if (ok) {
      _untrack(entry);
      _soft.remove(entry.clientId);
      if (!_outcomes.isClosed) {
        _outcomes.add(OutboxSentOutcome(entry, serverMessage));
      }
      await _store.delete(entry.clientId);
      return 'sent';
    }

    final classified = classifySendFailure(failure);
    final softInfo = _soft[entry.clientId];
    final attempts = math.max(entry.attempts, softInfo?.attempts ?? 0) + 1;
    final ageMs = _now() - entry.createdAtMs;
    final tooOld = ageMs > maxAgeMs;

    if (classified.rejected || attempts >= maxAttempts || tooOld) {
      _untrack(entry);
      _soft.remove(entry.clientId);
      final kept = await _store.put(
        entry.copyWith(
          attempts: attempts,
          failed: true,
          failedAtMs: _now(),
          failReason: sendFailureKey(classified.reason),
        ),
        expectedEpoch: epoch,
      );
      if (!kept) {
        await _store.delete(entry.clientId);
      }
      if (epoch != _store.epoch || _disposed) return 'stale';
      if (!_outcomes.isClosed) {
        _outcomes.add(OutboxFailedOutcome(entry, classified));
      }
      return 'failed';
    }

    final delay = outboxRetryDelay(attempts);
    final nextAt = _now() + delay.inMilliseconds;
    _soft[entry.clientId] = (attempts: attempts, nextAttemptAtMs: nextAt);
    await _store.put(
      entry.copyWith(attempts: attempts, nextAttemptAtMs: nextAt),
      expectedEpoch: epoch,
    );
    _scheduleFlush(delay);
    return 'rescheduled';
  }

  Future<void> _runFlush({bool ignoreBackoff = false}) async {
    final userId = _userId;
    if (userId == null || userId.isEmpty) return;
    final epoch = _store.epoch;
    final entries = await _store.all(userId);
    final byConv = <String, List<OutboxEntry>>{};

    for (final entry in entries) {
      if (entry.failed) {
        final failedAt = entry.failedAtMs ?? 0;
        if (failedAt > 0 && _now() - failedAt > failedKeepMs) {
          await _store.delete(entry.clientId);
        }
        continue;
      }
      _track(entry);
      final key = entry.orderKey.isNotEmpty ? entry.orderKey : entry.conversationId;
      byConv.putIfAbsent(key, () => <OutboxEntry>[]).add(entry);
    }

    int? earliestWaitMs;
    var networkDown = false;

    for (final mapEntry in byConv.entries) {
      if (networkDown) break;
      final convKey = mapEntry.key;
      final list = mapEntry.value;
      final convPending = _pendingByConv[convKey] ?? const <String>[];
      final listIds = <String>{for (final e in list) e.clientId};
      final ahead = convPending.any((id) => _isInFlight(id) && !listIds.contains(id));
      if (ahead) continue;

      for (final entry in list) {
        if (_userId != entry.userId || _store.epoch != epoch || _disposed) return;
        if (_isInFlight(entry.clientId)) break;

        final dueAt = math.max(
          entry.nextAttemptAtMs,
          _soft[entry.clientId]?.nextAttemptAtMs ?? 0,
        );
        final waitMs = ignoreBackoff ? 0 : dueAt - _now();
        if (waitMs > 0) {
          earliestWaitMs =
              earliestWaitMs == null ? waitMs : math.min(earliestWaitMs, waitMs);
          break;
        }

        _inFlight[entry.clientId] = _now();
        OutboxSendResult result;
        try {
          result = await _sendWithWatchdog(entry);
        } finally {
          _inFlight.remove(entry.clientId);
        }

        switch (result) {
          case OutboxSendOk(:final message):
            await _settle(
              entry,
              ok: true,
              serverMessage: message,
              epoch: epoch,
            );
            continue;
          case OutboxSendFailed(:final failure, :final offline):
            if (offline) return;
            final settled = await _settle(
              entry,
              ok: false,
              failure: failure,
              epoch: epoch,
            );
            final classified = classifySendFailure(failure);
            if (!classified.rejected && classified.reason == SendFailureReason.network) {
              networkDown = true;
              if (settled == 'failed') {
                earliestWaitMs = earliestWaitMs == null
                    ? retryBaseMs
                    : math.min(earliestWaitMs, retryBaseMs);
              }
              break;
            }
            if (settled == 'rescheduled') break;
        }
        if (networkDown) break;
      }
    }

    if (earliestWaitMs != null) {
      _scheduleFlush(Duration(milliseconds: earliestWaitMs));
    }
  }

  Future<void> _deliverUnsaved(
    OutboxEntry entry,
    int epoch, {
    required bool blocked,
  }) async {
    if (epoch != _store.epoch || _disposed) return;
    if (blocked) {
      if (!_outcomes.isClosed) {
        _outcomes.add(
          OutboxFailedOutcome(
            entry,
            const ClassifiedSendFailure(
              rejected: false,
              reason: SendFailureReason.network,
            ),
          ),
        );
      }
      return;
    }
    _track(entry);
    _inFlight[entry.clientId] = _now();
    OutboxSendResult result;
    try {
      result = await _sendWithWatchdog(entry);
    } finally {
      _inFlight.remove(entry.clientId);
      _untrack(entry);
    }
    if (epoch != _store.epoch || _disposed) return;
    switch (result) {
      case OutboxSendOk(:final message):
        if (!_outcomes.isClosed) {
          _outcomes.add(OutboxSentOutcome(entry, message));
        }
      case OutboxSendFailed(:final failure):
        if (!_outcomes.isClosed) {
          _outcomes.add(
            OutboxFailedOutcome(entry, classifySendFailure(failure)),
          );
        }
    }
    unawaited(flush());
  }

  void _clearMemoryMaps() {
    _inFlight.clear();
    _soft.clear();
    _pendingByConv.clear();
    _loadedForUserId = null;
    _lastAckTimeoutAtMs = 0;
    _timer?.cancel();
    _timer = null;
    _timerAtMs = 0;
  }

  /// Generates a CSPRNG client message ID (`crypto.randomUUID`).
  static String generateClientId() {
    final rng = math.Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    String hex(int start, int end) => bytes
        .sublist(start, end)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
  }
}

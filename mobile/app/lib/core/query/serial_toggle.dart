import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What a toggle sends and hears back ([SerialToggles.request]).
class ToggleIo<R> {
  const ToggleIo({required this.send, this.onConfirmed, this.onFailed});

  /// Asks the server for [target] (true: on).
  final Future<R> Function(bool target) send;

  /// A request succeeded; [isFinal] when nothing more will be sent for this
  /// burst of taps.
  final void Function(bool target, R response, bool isFinal)? onConfirmed;

  /// A request failed. The server is still at `confirmed`; restore it if the
  /// screen shows `desired` and they differ. `lastResponse` is what the last
  /// successful request of the burst returned, if any did.
  final void Function(Object error, ({bool desired, bool confirmed, R? lastResponse}) state)? onFailed;
}

/// Ordered, coalesced requests for on/off actions (save, follow, join): the
/// web's serialToggle.js.
///
/// Per entity key, at most one request is in flight and nothing is aborted
/// (an aborted request may still have reached the server). A tap while one is
/// out only records the newest intent; when it returns, one follow-up goes if
/// that intent still differs from what the server holds. The server sees the
/// person's actions in order, and a burst of taps costs at most two requests.
/// The first tap is sent at once. Callers keep their own optimistic writes.
class SerialToggles {
  final _entries = <String, _Toggle<Object?>>{};

  /// Records a tap's [intent] for [key] (e.g. `savePost:<id>`) and makes sure
  /// the server follows it. The [io] of the latest tap is the one used.
  void request<R>(String key, bool intent, ToggleIo<R> io) {
    final existing = _entries[key];
    final entry = existing ?? _Toggle<Object?>(confirmed: !intent, desired: intent);
    if (existing == null) _entries[key] = entry;
    entry
      ..desired = intent
      ..io = _erase(io);
    _pump(key, entry);
  }

  /// True while a request for [key] is out or about to go.
  bool isPending(String key) => _entries.containsKey(key);

  void _pump(String key, _Toggle<Object?> entry) {
    if (entry.inFlight) return;
    if (entry.desired == entry.confirmed) {
      _entries.remove(key);
      return;
    }
    entry.inFlight = true;
    final target = entry.desired;
    unawaited(
      entry.io.send(target).then(
        (response) {
          entry
            ..inFlight = false
            ..confirmed = target
            ..lastResponse = response;
          entry.io.onConfirmed?.call(target, response, entry.desired == target);
          _pump(key, entry);
        },
        onError: (Object error) {
          entry.inFlight = false;
          _entries.remove(key);
          entry.io.onFailed?.call(error, (
            desired: entry.desired,
            confirmed: entry.confirmed,
            lastResponse: entry.lastResponse,
          ));
        },
      ),
    );
  }

  static ToggleIo<Object?> _erase<R>(ToggleIo<R> io) {
    final confirmed = io.onConfirmed;
    final failed = io.onFailed;
    return ToggleIo<Object?>(
      send: io.send,
      onConfirmed: confirmed == null ? null : (target, response, last) => confirmed(target, response as R, last),
      onFailed: failed == null
          ? null
          : (error, state) => failed(error, (
              desired: state.desired,
              confirmed: state.confirmed,
              lastResponse: state.lastResponse as R?,
            )),
    );
  }
}

class _Toggle<R> {
  _Toggle({required this.confirmed, required this.desired});

  bool confirmed;
  bool desired;
  bool inFlight = false;
  R? lastResponse;
  late ToggleIo<R> io;
}

/// The app's toggles: one set for the session.
final serialTogglesProvider = Provider<SerialToggles>((ref) => SerialToggles());

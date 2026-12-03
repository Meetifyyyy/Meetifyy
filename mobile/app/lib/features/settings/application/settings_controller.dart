import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/session/session_status.dart';

/// Holds synced [UserSettings], handles sequenced optimistic toggle saves,
/// profile/academic saves, and password changes (`SettingsRoute.jsx`).
@immutable
class SettingsState {
  const SettingsState({
    this.settings = const UserSettings(),
    this.loaded = false,
    this.loading = false,
  });

  final UserSettings settings;
  final bool loaded;
  final bool loading;

  SettingsState copyWith({
    UserSettings? settings,
    bool? loaded,
    bool? loading,
  }) =>
      SettingsState(
        settings: settings ?? this.settings,
        loaded: loaded ?? this.loaded,
        loading: loading ?? this.loading,
      );
}

final settingsControllerProvider =
    NotifierProvider<SettingsController, SettingsState>(SettingsController.new);

class SettingsController extends Notifier<SettingsState> {
  final Map<String, int> _toggleSeq = <String, int>{};
  final Map<String, bool> _toggleConfirmed = <String, bool>{};

  /// "Who can contact me" choices made since the settings were last read: they
  /// outrank any answer whose request may have gone out before them.
  final Map<String, String> _chosen = <String, String>{};
  Map<String, String> _waiting = <String, String>{};
  bool _savingChoices = false;
  int _session = 0;

  MeetifyyApi get _api => ref.read(apiProvider);

  @override
  SettingsState build() {
    // Watch only user id so patching the same user's settings/profile never
    // resets in-flight optimistic toggle sequence tracking.
    ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    final user = ref.read(sessionControllerProvider).user;
    _toggleSeq.clear();
    _toggleConfirmed.clear();
    _chosen.clear();
    _waiting = <String, String>{};
    _savingChoices = false;
    _session++;
    final initial = user?.settingsMap != null
        ? UserSettings.fromJson(user!.settingsMap)
        : const UserSettings();
    return SettingsState(settings: initial);
  }

  /// Syncs `POST /api/auth/sync` and `GET /api/users/me/settings` in parallel.
  Future<void> syncOnOpen() async {
    if (ref.read(sessionStatusProvider) != SessionStatus.signedIn) return;
    if (state.loading) return;
    if (!_savingChoices) _chosen.clear();
    state = state.copyWith(loading: true);
    try {
      final results = await Future.wait<Object?>([
        _api.auth.sync().then<Object?>((v) => v).catchError((Object _) => null),
        _api.users.getSettings().then<Object?>((v) => v).catchError((Object _) => null),
      ]);
      if (!ref.mounted) return;
      final synced = results[0] as SessionProfile?;
      final settings = (results[1] as UserSettings?)?.copyWith(contactChoices: _chosen);
      if (synced != null) {
        final merged = settings != null
            ? synced.user.copyWithJson({'settings': settings.toJson()})
            : synced.user;
        await ref.read(sessionControllerProvider.notifier).profileUpdated(merged);
      } else if (settings != null) {
        await ref.read(sessionControllerProvider.notifier).patchProfile({
          'settings': settings.toJson(),
        });
      }
      if (!ref.mounted) return;
      state = state.copyWith(
        settings: settings ?? state.settings,
        loaded: true,
        loading: false,
      );
    } catch (_) {
      if (ref.mounted) state = state.copyWith(loading: false);
    }
  }

  /// Optimistically flips a boolean setting and rolls back only if this
  /// mutation is still the latest sequence for [key] (`saveToggle`).
  Future<bool> saveToggle({
    required String key,
    required bool next,
    required String errorFallback,
  }) async {
    final prevConfirmed = _toggleConfirmed[key] ?? state.settings.flagByKey(key) ?? !next;
    final seq = (_toggleSeq[key] ?? 0) + 1;
    _toggleSeq[key] = seq;

    final optimistic = state.settings.withFlag(key, next);
    state = state.copyWith(settings: optimistic);
    unawaited(
      ref.read(sessionControllerProvider.notifier).patchProfile({
        'settings': optimistic.toJson(),
      }),
    );

    try {
      final saved = await _api.users.updateSettings({key: next});
      if (!ref.mounted) return true;
      final updated = saved.copyWith(contactChoices: _chosen);
      _toggleConfirmed[key] = next;
      if (_toggleSeq[key] == seq) {
        state = state.copyWith(settings: updated, loaded: true);
        unawaited(
          ref.read(sessionControllerProvider.notifier).patchProfile({
            'settings': updated.toJson(),
          }),
        );
      }
      return true;
    } on ApiFailure catch (err) {
      if (!ref.mounted) return false;
      if (_toggleSeq[key] == seq) {
        final reverted = state.settings.withFlag(key, prevConfirmed);
        state = state.copyWith(settings: reverted);
        unawaited(
          ref.read(sessionControllerProvider.notifier).patchProfile({
            'settings': reverted.toJson(),
          }),
        );
        ref.read(toastsProvider).error(
              err.message.trim().isNotEmpty ? err.message.trim() : errorFallback,
            );
      }
      return false;
    } catch (_) {
      if (!ref.mounted) return false;
      if (_toggleSeq[key] == seq) {
        final reverted = state.settings.withFlag(key, prevConfirmed);
        state = state.copyWith(settings: reverted);
        ref.read(toastsProvider).error(errorFallback);
      }
      return false;
    }
  }

  /// Shows [value] for a [contactSettingKeys] setting at once and saves it in
  /// the background. One request at a time, carrying whatever was chosen last:
  /// two sent together can arrive in either order (`contactChoices.js`).
  Future<void> chooseContact(String key, String value) async {
    final session = _session;
    _chosen[key] = value;
    _waiting[key] = value;
    final before = state.settings;
    _showContact({key: value});
    if (_savingChoices) return;
    _savingChoices = true;
    final saved = {for (final k in contactSettingKeys) k: before.contactChoice(k)};
    while (_waiting.isNotEmpty) {
      final batch = _waiting;
      _waiting = <String, String>{};
      try {
        await _api.users.updateSettings(batch);
        if (!ref.mounted || session != _session) return;
        saved.addAll(batch);
      } on Object {
        if (!ref.mounted || session != _session) return;
        // A newer choice for the same setting is about to be tried: leave it.
        final back = {
          for (final k in batch.keys)
            if (!_waiting.containsKey(k)) k: saved[k]!,
        };
        if (back.isEmpty) continue;
        back.keys.forEach(_chosen.remove);
        _showContact(back);
        ref.read(toastsProvider).error("Couldn't save your choice. Try again.");
      }
    }
    _savingChoices = false;
  }

  void _showContact(Map<String, String> choices) {
    final settings = state.settings.copyWith(contactChoices: choices);
    state = state.copyWith(settings: settings);
    unawaited(
      ref.read(sessionControllerProvider.notifier).patchProfile({
        'settings': settings.toJson(),
      }),
    );
  }

  /// `PATCH /api/users/me` with profile fields, updating local session state.
  Future<void> saveProfile({
    required String displayName,
    required String bio,
    String? birthday,
    String? gender,
  }) async {
    final payload = <String, Object?>{
      'displayName': displayName.trim(),
      'bio': bio.trim(),
      if (birthday != null && birthday.isNotEmpty) 'birthday': birthday,
      if (gender != null && gender.isNotEmpty) 'gender': gender,
    };
    final updated = await _api.users.updateMe(payload);
    if (!ref.mounted) return;
    final current = ref.read(sessionControllerProvider).user;
    final flags = current?.profileCompletion;
    final patch = Map<String, Object?>.of(updated.json);
    if (gender != null && gender.isNotEmpty && flags != null) {
      patch['profileCompletion'] = flags.copyWith(needsGender: false).toJson();
    }
    await ref.read(sessionControllerProvider.notifier).patchProfile(patch);
  }

  /// `PATCH /api/users/me` with academic fields.
  Future<void> saveAcademic({
    required String course,
    required String branch,
    required int passingYear,
  }) async {
    final updated = await _api.users.updateMe({
      'course': course,
      'branch': branch,
      'passingYear': passingYear,
    });
    if (!ref.mounted) return;
    await ref.read(sessionControllerProvider.notifier).patchProfile(updated.json);
  }

  /// `POST /api/auth/change-password` + fire-and-forget security email.
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    await _api.auth.changePassword(
      currentPassword: currentPassword,
      newPassword: newPassword,
    );
    if (!ref.mounted) return;
    final user = ref.read(sessionControllerProvider).user;
    final timezone = await ref.read(timezoneProvider)();
    unawaited(
      _api.auth
          .notifyPasswordChanged(
            email: user?.email,
            name: user?.shownName,
            timezone: timezone,
            device: 'Meetifyy Android app',
          )
          .catchError((Object _) {}),
    );
  }
}

/// Active sessions / Devices panel provider (`GET /api/auth/sessions`).
final activeSessionsProvider = FutureProvider.autoDispose<List<AuthSessionInfo>>(
  (ref) => ref.watch(apiProvider).auth.listSessions(),
);

/// Account email status provider (`GET /api/account/email`).
final accountEmailStatusProvider = FutureProvider.autoDispose<Map<String, Object?>>(
  (ref) {
    ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    return ref.watch(apiProvider).account.emailStatus();
  },
);

/// Campus affiliation + owned/joined community standing (`GET /api/campus/affiliation`).
final campusStandingProvider = FutureProvider.autoDispose<CampusAffiliationStatus>(
  (ref) {
    ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    return ref.watch(apiProvider).campus.getAffiliation();
  },
);

/// Verification status provider (`GET /api/verification/status`).
final verificationStatusProvider = FutureProvider.autoDispose<VerificationStatusView>(
  (ref) {
    ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    return ref.watch(apiProvider).verification.getStatus();
  },
);

/// Help centre FAQ payload (`GET /api/support/help`).
final helpCentreProvider = FutureProvider.autoDispose<HelpCentreData>(
  (ref) => ref.watch(apiProvider).support.getHelpCentre(),
);

/// Support form metadata (`GET /api/support/meta`).
final supportFormMetaProvider = FutureProvider.autoDispose<SupportFormMeta>(
  (ref) => ref.watch(apiProvider).support.getFormMeta(),
);

/// Signed-in user's support requests (`GET /api/support/requests/mine`).
final mySupportRequestsProvider = FutureProvider.autoDispose<List<SupportRequestSummary>>(
  (ref) {
    final status = ref.watch(sessionStatusProvider);
    if (status != SessionStatus.signedIn) return Future.value(const <SupportRequestSummary>[]);
    return ref.watch(apiProvider).support.getMyRequests();
  },
);

/// Single support request detail (`GET /api/support/requests/mine/:ticketNumber`).
final supportRequestDetailProvider =
    FutureProvider.autoDispose.family<SupportRequestDetail, String>(
  (ref, ticketNumber) => ref.watch(apiProvider).support.getMyRequest(ticketNumber),
);

/// Public API health check (`GET /health`).
final serviceHealthProvider = FutureProvider.autoDispose<ServiceHealth>(
  (ref) => ref.watch(apiProvider).support.checkHealth(),
);

/// Blocked contacts state (`BlockedContacts.jsx`).
@immutable
class BlockedContactsState {
  const BlockedContactsState({
    this.contacts = const <BlockedContact>[],
    this.hasMore = false,
    this.nextOffset,
    this.loading = true,
    this.loadingMore = false,
    this.error,
    this.removingId,
  });

  final List<BlockedContact> contacts;
  final bool hasMore;
  final int? nextOffset;
  final bool loading;
  final bool loadingMore;
  final String? error;
  final String? removingId;

  BlockedContactsState copyWith({
    List<BlockedContact>? contacts,
    bool? hasMore,
    int? nextOffset,
    bool clearNextOffset = false,
    bool? loading,
    bool? loadingMore,
    String? error,
    bool clearError = false,
    String? removingId,
    bool clearRemovingId = false,
  }) =>
      BlockedContactsState(
        contacts: contacts ?? this.contacts,
        hasMore: hasMore ?? this.hasMore,
        nextOffset: clearNextOffset ? null : (nextOffset ?? this.nextOffset),
        loading: loading ?? this.loading,
        loadingMore: loadingMore ?? this.loadingMore,
        error: clearError ? null : (error ?? this.error),
        removingId: clearRemovingId ? null : (removingId ?? this.removingId),
      );
}

final blockedContactsControllerProvider =
    NotifierProvider.autoDispose<BlockedContactsController, BlockedContactsState>(
  BlockedContactsController.new,
);

class BlockedContactsController extends Notifier<BlockedContactsState> {
  static const int pageSize = 20;

  @override
  BlockedContactsState build() {
    unawaited(Future.microtask(loadInitial));
    return const BlockedContactsState();
  }

  Future<void> loadInitial() async {
    state = state.copyWith(loading: true, clearError: true);
    try {
      final page = await ref.read(apiProvider).users.getBlockedContacts(
            limit: pageSize,
            offset: 0,
          );
      if (!ref.mounted) return;
      state = BlockedContactsState(
        contacts: page.contacts,
        hasMore: page.hasMore,
        nextOffset: page.nextOffset,
        loading: false,
      );
    } on ApiFailure catch (err) {
      if (!ref.mounted) return;
      state = state.copyWith(
        loading: false,
        error: err.message.trim().isNotEmpty
            ? err.message.trim()
            : "Couldn't load your blocked contacts",
      );
    } catch (_) {
      if (!ref.mounted) return;
      state = state.copyWith(
        loading: false,
        error: "Couldn't load your blocked contacts",
      );
    }
  }

  Future<void> loadMore() async {
    if (state.loadingMore || !state.hasMore || state.nextOffset == null) return;
    state = state.copyWith(loadingMore: true, clearError: true);
    try {
      final page = await ref.read(apiProvider).users.getBlockedContacts(
            limit: pageSize,
            offset: state.nextOffset!,
          );
      if (!ref.mounted) return;
      final seen = <String>{for (final c in state.contacts) c.id};
      final merged = <BlockedContact>[
        ...state.contacts,
        for (final c in page.contacts)
          if (seen.add(c.id)) c,
      ];
      state = state.copyWith(
        contacts: List.unmodifiable(merged),
        hasMore: page.hasMore,
        nextOffset: page.nextOffset,
        clearNextOffset: page.nextOffset == null,
        loadingMore: false,
      );
    } on ApiFailure catch (err) {
      if (!ref.mounted) return;
      state = state.copyWith(
        loadingMore: false,
        error: err.message.trim().isNotEmpty ? err.message.trim() : "Couldn't load more",
      );
    } catch (_) {
      if (!ref.mounted) return;
      state = state.copyWith(loadingMore: false, error: "Couldn't load more");
    }
  }

  /// Unblocks [contactId], animates removal for 220ms, and deliberately shows
  /// NO success toast (privacy against shoulder-surfing, matching Capacitor).
  Future<bool> unblock(String contactId) async {
    state = state.copyWith(clearError: true);
    try {
      await ref.read(apiProvider).users.unblockContact(contactId);
      if (!ref.mounted) return true;
      state = state.copyWith(removingId: contactId);
      await Future<void>.delayed(const Duration(milliseconds: 220));
      if (!ref.mounted) return true;
      state = state.copyWith(
        contacts: List.unmodifiable([
          for (final c in state.contacts)
            if (c.id != contactId) c,
        ]),
        clearRemovingId: true,
      );
      return true;
    } on ApiFailure catch (err) {
      if (!ref.mounted) return false;
      state = state.copyWith(
        error: err.message.trim().isNotEmpty
            ? err.message.trim()
            : "Couldn't unblock this contact",
      );
      return false;
    } catch (_) {
      if (!ref.mounted) return false;
      state = state.copyWith(error: "Couldn't unblock this contact");
      return false;
    }
  }
}

/// 2-step live verification submission helper (`SettingsVerificationPanel.jsx`).
Future<void> submitVerificationCapture({
  required WidgetRef ref,
  required String method,
  required String kind,
  required Uint8List bytes,
  required ValueChanged<String> onStage,
}) async {
  final api = ref.read(apiProvider);
  onStage('Uploading…');
  final mediaId = await api.verification.uploadCapture(kind: kind, bytes: bytes);
  onStage('Submitting for review…');
  await api.verification.submitLiveRequest(method: method, mediaId: mediaId);
  try {
    final synced = await api.auth.sync();
    await ref.read(sessionControllerProvider.notifier).profileUpdated(synced.user);
  } catch (_) {
    // Verification status refetch still picks up PENDING.
  }
  ref.invalidate(verificationStatusProvider);
}

/// Formats file size in human units matching `useSupportAttachments.js`.
String formatSupportBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
  return '${(kb / 1024).toStringAsFixed(1)} MB';
}

/// Validates support request fields matching `SupportRequestModal.jsx`.
Map<String, String> validateSupportForm({
  required bool guest,
  required String name,
  required String email,
  required String category,
  required String subject,
  required String description,
}) {
  final errors = <String, String>{};
  if (guest) {
    if (name.trim().length < 2) errors['name'] = 'Enter your name.';
    if (!RegExp(r'^\S+@\S+\.\S+$').hasMatch(email.trim())) {
      errors['email'] = 'Enter an email address we can reply to.';
    }
  }
  if (category.trim().isEmpty) {
    errors['category'] = 'Choose what this is about.';
  }
  if (subject.trim().length < 3) {
    errors['subject'] = 'Add a short summary (at least 3 characters).';
  }
  if (description.trim().length < 20) {
    errors['description'] = 'A little more detail, please (at least 20 characters).';
  }
  return errors;
}

/// Error message mapper for support request submission (`SupportRequestModal.jsx`).
String describeSupportSubmitError(Object error) {
  if (error is NetworkFailure || error is TimeoutFailure) {
    return 'We could not reach Meetifyy. Check your connection and try again. Nothing you wrote has been lost.';
  }
  if (error is HttpFailure) {
    if (error.status == 429) {
      return error.message.trim().isNotEmpty
          ? error.message.trim()
          : 'You have sent several requests recently. Please wait a little before sending another.';
    }
    if (error.status >= 500) {
      return 'Something went wrong on our side and this was not sent. Please try again in a moment.';
    }
    if (error.message.trim().isNotEmpty) return error.message.trim();
    return 'This could not be sent. Check the form and try again.';
  }
  return 'We could not reach Meetifyy. Check your connection and try again. Nothing you wrote has been lost.';
}

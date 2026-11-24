import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/session/session_controller.dart';

@immutable
class CampusAffiliationState {
  const CampusAffiliationState({
    this.status,
    this.loading = false,
    this.hasFetched = false,
    this.isLegacyFallback = false,
    this.error,
  });

  final CampusAffiliationStatus? status;
  final bool loading;
  final bool hasFetched;
  final bool isLegacyFallback;
  final Object? error;

  PendingCampusAffiliation? get pending => status?.pending;

  bool isActiveFor(CurrentUser? user) {
    if (user == null) return false;
    final fromServer = status?.affiliation;
    if (hasFetched && !isLegacyFallback) {
      return fromServer?.isActive == true;
    }
    return user.hasActiveCampusAffiliation;
  }

  String? collegeNameFor(CurrentUser? user) {
    final fromAff = status?.affiliation?.collegeName;
    if (fromAff != null && fromAff.isNotEmpty) return fromAff;
    return user?.collegeName;
  }
}

final campusAffiliationProvider =
    NotifierProvider<CampusAffiliationController, CampusAffiliationState>(
  CampusAffiliationController.new,
);

/// Owns the user's campus affiliation & pending OTP challenge (`useCampusAffiliation`).
class CampusAffiliationController extends Notifier<CampusAffiliationState> {
  Future<void>? _inFlight;

  MeetifyyApi get _api => ref.read(apiProvider);

  @override
  CampusAffiliationState build() {
    ref.watch(
      sessionControllerProvider.select(
        (s) => (
          s.user?.id,
          s.user?.collegeId,
          s.user?.campusAffiliation?.active,
          s.user?.verificationStatus,
        ),
      ),
    );
    ref.listen<bool>(onlineProvider, (prev, next) {
      if (prev == false && next == true && !state.hasFetched) {
        unawaited(refresh());
      }
    });
    _inFlight = null;
    final initial = _seedFromSession();
    return initial;
  }

  CampusAffiliationState _seedFromSession() {
    final user = ref.read(sessionControllerProvider).user;
    if (user == null) return const CampusAffiliationState();
    final aff = user.campusAffiliation;
    if (aff != null) {
      return CampusAffiliationState(
        status: CampusAffiliationStatus(affiliation: aff),
      );
    }
    return const CampusAffiliationState();
  }

  Future<void> ensureLoaded() {
    if (!ref.mounted) return Future.value();
    if (state.hasFetched) return Future.value();
    return _inFlight ??= _load().whenComplete(() => _inFlight = null);
  }

  Future<void> refresh() {
    if (!ref.mounted) return Future.value();
    return _inFlight ??= _load().whenComplete(() => _inFlight = null);
  }

  Future<void> _load() async {
    final user = ref.read(sessionControllerProvider).user;
    if (user == null) return;
    if (!state.hasFetched) {
      state = CampusAffiliationState(
        status: state.status,
        loading: true,
        hasFetched: state.hasFetched,
      );
    }
    try {
      final fetched = await _api.campus.getAffiliation();
      if (!ref.mounted) return;
      state = CampusAffiliationState(
        status: fetched,
        loading: false,
        hasFetched: true,
      );
    } on HttpFailure catch (error) {
      if (!ref.mounted) return;
      if (error.status == 404) {
        // API predates college-email affiliations; fall back to selfie + collegeId.
        state = CampusAffiliationState(
          status: state.status,
          loading: false,
          hasFetched: true,
          isLegacyFallback: true,
        );
        return;
      }
      state = CampusAffiliationState(
        status: state.status,
        loading: false,
        hasFetched: state.hasFetched,
        error: error,
      );
    } on Object catch (error) {
      if (!ref.mounted) return;
      state = CampusAffiliationState(
        status: state.status,
        loading: false,
        hasFetched: state.hasFetched,
        error: error,
      );
    }
  }

  Future<void> applyVerified(CampusAffiliationView affiliation) async {
    final current = state.status;
    state = CampusAffiliationState(
      status: CampusAffiliationStatus(
        affiliation: affiliation,
        pending: null,
        joinedCommunitiesCount: current?.joinedCommunitiesCount ?? 0,
        ownedCommunities: current?.ownedCommunities ?? const [],
      ),
      loading: false,
      hasFetched: true,
    );
    await ref.read(sessionControllerProvider.notifier).patchProfile({
      'campusAffiliation': affiliation.toJson(),
      'collegeId': affiliation.collegeId,
      'collegeName': affiliation.collegeName,
      if (affiliation.collegeEmail != null) 'collegeEmail': affiliation.collegeEmail,
    });
  }

  void clearPending() {
    final current = state.status;
    if (current == null || current.pending == null) return;
    state = CampusAffiliationState(
      status: CampusAffiliationStatus(
        affiliation: current.affiliation,
        pending: null,
        joinedCommunitiesCount: current.joinedCommunitiesCount,
        ownedCommunities: current.ownedCommunities,
      ),
      loading: state.loading,
      hasFetched: state.hasFetched,
      isLegacyFallback: state.isLegacyFallback,
      error: state.error,
    );
  }
}

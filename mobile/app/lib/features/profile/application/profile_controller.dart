import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/media/image_upload.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/social/follow_state.dart';
import '../../../shared/social/profile_cache.dart';
import '../../posts/posts.dart';
import '../../../core/network/retry_hint.dart';

@immutable
class ProfileViewState {
  const ProfileViewState({
    this.profile,
    this.posts = const <Post>[],
    this.postsNextCursor,
    this.loadingProfile = false,
    this.loadingPosts = false,
    this.loadingMorePosts = false,
    this.notFound = false,
    this.error,
    this.pendingCoverCss,
    this.pendingCoverBytes,
    this.coverUploadProgress,
    this.savingAvatar = false,
  });

  final UserProfile? profile;
  final List<Post> posts;
  final String? postsNextCursor;
  final bool loadingProfile;
  final bool loadingPosts;
  final bool loadingMorePosts;
  final bool notFound;
  final Object? error;
  final String? pendingCoverCss;
  final Uint8List? pendingCoverBytes;
  final double? coverUploadProgress;
  final bool savingAvatar;

  bool get hasMorePosts =>
      postsNextCursor != null && postsNextCursor!.isNotEmpty;

  ProfileViewState copyWith({
    UserProfile? profile,
    List<Post>? posts,
    String? postsNextCursor,
    bool clearPostsNextCursor = false,
    bool? loadingProfile,
    bool? loadingPosts,
    bool? loadingMorePosts,
    bool? notFound,
    Object? error,
    bool clearError = false,
    String? pendingCoverCss,
    bool clearPendingCoverCss = false,
    Uint8List? pendingCoverBytes,
    bool clearPendingCoverBytes = false,
    double? coverUploadProgress,
    bool clearCoverUploadProgress = false,
    bool? savingAvatar,
  }) =>
      ProfileViewState(
        profile: profile ?? this.profile,
        posts: posts ?? this.posts,
        postsNextCursor: clearPostsNextCursor
            ? null
            : (postsNextCursor ?? this.postsNextCursor),
        loadingProfile: loadingProfile ?? this.loadingProfile,
        loadingPosts: loadingPosts ?? this.loadingPosts,
        loadingMorePosts: loadingMorePosts ?? this.loadingMorePosts,
        notFound: notFound ?? this.notFound,
        error: clearError ? null : (error ?? this.error),
        pendingCoverCss: clearPendingCoverCss
            ? null
            : (pendingCoverCss ?? this.pendingCoverCss),
        pendingCoverBytes: clearPendingCoverBytes
            ? null
            : (pendingCoverBytes ?? this.pendingCoverBytes),
        coverUploadProgress: clearCoverUploadProgress
            ? null
            : (coverUploadProgress ?? this.coverUploadProgress),
        savingAvatar: savingAvatar ?? this.savingAvatar,
      );
}

final profileControllerProvider = NotifierProvider.autoDispose
    .family<ProfileController, ProfileViewState, String>(
  ProfileController.new,
);

class ProfileController extends Notifier<ProfileViewState> {
  ProfileController(this.username);

  final String username;
  CancelToken? _coverUploadCancel;

  MeetifyyApi get _api => ref.read(apiProvider);
  UserProfileCacheController get _profileCache =>
      ref.read(userProfileCacheProvider.notifier);

  bool get _isOwnProfile {
    final self = ref.read(sessionControllerProvider).user;
    if (self == null) return false;
    final cleanTarget = username.trim().toLowerCase();
    return cleanTarget.isEmpty ||
        cleanTarget == self.username.trim().toLowerCase();
  }

  @override
  ProfileViewState build() {
    ref.onDispose(() {
      _coverUploadCancel?.cancel('disposed');
    });

    ref.listen<Set<String>>(deletedPostIdsProvider, (_, deleted) {
      for (final post in state.posts.where((p) => deleted.contains(p.id)).toList()) {
        removePost(post.id);
      }
    });

    final key = username.trim().toLowerCase();
    final cached = key.isNotEmpty ? ref.read(userProfileEntityProvider(key)) : null;

    // Keep state in sync with live follow / avatar / cover patches from the
    // shared profile cache.
    if (key.isNotEmpty) {
      ref.listen<UserProfile?>(userProfileEntityProvider(key), (_, next) {
        if (next != null && next != state.profile) {
          state = state.copyWith(profile: next);
        }
      });
    }

    if (key.isNotEmpty) {
      unawaited(Future.microtask(() => refresh(initial: cached == null)));
    }

    return ProfileViewState(
      profile: cached,
      loadingProfile: cached == null,
      loadingPosts: true,
    );
  }

  /// The signed-in account's saved profile as a [UserProfile], when this is
  /// that account's own page; null otherwise or when it does not read.
  UserProfile? _savedOwnProfile() {
    final self = ref.read(sessionControllerProvider).user;
    if (self == null || !_isOwnProfile) return null;
    try {
      return UserProfile.fromJson(self.json);
    } on ApiFailure {
      return null;
    }
  }

  /// Refreshes both the user profile and their posts in parallel.
  /// When [initial] is false (pull-to-refresh), existing data stays on screen
  /// so the gesture never snaps to a skeleton (`ProfilePage.jsx` `handleRefresh`).
  Future<void> refresh({bool initial = false}) async {
    final target = username.trim();
    if (target.isEmpty || !ref.mounted) return;
    if (initial && state.profile == null) {
      state = state.copyWith(loadingProfile: true, clearError: true);
    }

    final requestedAt = DateTime.now().millisecondsSinceEpoch;

    Future<void> loadProfile() async {
      try {
        final fetched = await _api.users.getByUsername(target);
        if (!ref.mounted) return;
        _profileCache.put(fetched);
        ref
            .read(followGraphProvider.notifier)
            .seedFromProfile(fetched, generatedAtMs: requestedAt);

        if (_isOwnProfile) {
          final patch = <String, Object?>{
            if (fetched.stats != null) 'followersCount': fetched.stats!.followers,
            if (fetched.stats != null) 'followingCount': fetched.stats!.following,
            if (fetched.cover != null) 'cover': fetched.cover,
            if (fetched.avatar != null) 'avatar': fetched.avatar,
            if (fetched.bio != null) 'bio': fetched.bio,
          };
          if (patch.isNotEmpty) {
            unawaited(ref.read(sessionControllerProvider.notifier).patchProfile(patch));
          }
        }

        state = state.copyWith(
          profile: fetched,
          loadingProfile: false,
          notFound: false,
          clearError: true,
        );
      } on HttpFailure catch (failure) {
        if (!ref.mounted) return;
        if (failure.status >= 400 && failure.status < 500) {
          state = state.copyWith(
            loadingProfile: false,
            notFound: true,
            clearError: true,
          );
        } else {
          state = state.copyWith(loadingProfile: false, error: failure);
        }
      } on Object catch (error) {
        if (!ref.mounted) return;
        // Own profile with no connection and no kept answer: the header from the
        // profile saved at sign-in (name, picture, cover, bio, counts), the same
        // data the drawer and Settings already show. Not put in the shared
        // profile cache: it is what the device knew, not what the server says.
        final saved = isConnectionFailure(error) && state.profile == null ? _savedOwnProfile() : null;
        state = saved != null
            ? state.copyWith(profile: saved, loadingProfile: false, clearError: true)
            : state.copyWith(loadingProfile: false, error: error);
      }
    }

    Future<void> loadPosts() async {
      try {
        final page = await _api.posts.getUserPosts(target, limit: 20);
        if (!ref.mounted) return;
        ref.read(postCacheControllerProvider).putAll(page.posts);
        state = state.copyWith(
          posts: page.posts,
          postsNextCursor: page.nextCursor,
          clearPostsNextCursor: page.nextCursor == null,
          loadingPosts: false,
        );
      } on Object {
        if (!ref.mounted) return;
        state = state.copyWith(loadingPosts: false);
      }
    }

    await Future.wait([loadProfile(), loadPosts()]);
  }

  /// Loads the next page of posts for this profile.
  Future<void> loadMorePosts() async {
    if (state.loadingMorePosts || !state.hasMorePosts) return;
    final target = username.trim();
    if (target.isEmpty) return;

    state = state.copyWith(loadingMorePosts: true);
    try {
      final page = await _api.posts.getUserPosts(
        target,
        limit: 20,
        cursor: state.postsNextCursor,
      );
      if (!ref.mounted) return;
      ref.read(postCacheControllerProvider).putAll(page.posts);
      final seen = {for (final p in state.posts) p.id};
      final merged = <Post>[
        ...state.posts,
        for (final p in page.posts)
          if (!seen.contains(p.id)) p,
      ];
      state = state.copyWith(
        posts: merged,
        postsNextCursor: page.nextCursor,
        clearPostsNextCursor: page.nextCursor == null,
        loadingMorePosts: false,
      );
    } on Object {
      if (!ref.mounted) return;
      state = state.copyWith(loadingMorePosts: false);
    }
  }

  /// Removes a deleted post from this profile's list and decrements the count.
  void removePost(String postId) {
    // Already removed: the count goes down once.
    if (!state.posts.any((p) => p.id == postId)) return;
    final next = [
      for (final p in state.posts)
        if (p.id != postId) p,
    ];
    state = state.copyWith(posts: next);
    _profileCache.patch(username, (p) {
      final cur = p.stats?.posts ?? next.length + 1;
      return p.copyWith(
        stats: (p.stats ?? const UserProfileStats())
            .copyWith(posts: cur > 0 ? cur - 1 : 0),
      );
    });
  }

  /// Optimistically saves a preset pattern/gradient cover CSS string.
  Future<void> saveCoverCss(String css) async {
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return;
    }
    _coverUploadCancel?.cancel('superseded');
    _coverUploadCancel = null;
    state = state.copyWith(
      pendingCoverCss: css,
      clearPendingCoverBytes: true,
      clearCoverUploadProgress: true,
    );

    try {
      final updated = await _api.users.updateMe({'cover': css});
      if (!ref.mounted) return;
      await ref.read(sessionControllerProvider.notifier).profileUpdated(updated);
      _profileCache.patch(username, (p) => p.copyWith(cover: css));
      state = state.copyWith(
        profile: state.profile?.copyWith(cover: css),
        clearPendingCoverCss: true,
      );
    } on Object {
      if (!ref.mounted) return;
      state = state.copyWith(clearPendingCoverCss: true);
      ref.read(toastsProvider).error("Couldn't update cover");
    }
  }

  /// Optimistically previews and uploads a cropped cover photo (`3:1`, `<=1920`).
  Future<void> uploadCoverPhoto(PickedImage cropped) async {
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return;
    }
    _coverUploadCancel?.cancel('superseded');
    final cancel = CancelToken();
    _coverUploadCancel = cancel;

    state = state.copyWith(
      clearPendingCoverCss: true,
      pendingCoverBytes: cropped.bytes,
      coverUploadProgress: 0.15,
    );

    try {
      final uploaded = await uploadProcessedImage(
        mediaApi: _api.media,
        bytes: cropped.bytes,
        filename: cropped.filename,
        folder: 'profile-covers',
        maxEdge: 1920,
        thumbEdge: null,
        cancel: cancel,
      );
      if (!ref.mounted || cancel.isCancelled) return;
      state = state.copyWith(coverUploadProgress: 0.85);

      final coverValue = uploaded.media.publicUrl.isNotEmpty
          ? uploaded.media.publicUrl
          : uploaded.media.key;
      final updated = await _api.users.updateMe({'cover': coverValue});
      if (!ref.mounted || cancel.isCancelled) return;

      await ref.read(sessionControllerProvider.notifier).profileUpdated(updated);
      _profileCache.patch(username, (p) => p.copyWith(cover: coverValue));
      state = state.copyWith(
        profile: state.profile?.copyWith(cover: coverValue),
        clearPendingCoverBytes: true,
        clearCoverUploadProgress: true,
      );
    } on CancelledFailure {
      // Superseded by another cover choice.
    } on Object catch (error) {
      if (!ref.mounted || cancel.isCancelled) return;
      state = state.copyWith(
        clearPendingCoverBytes: true,
        clearCoverUploadProgress: true,
      );
      ref.read(toastsProvider).error("Couldn't upload the cover. ${retryHint(error)}");
    } finally {
      if (identical(_coverUploadCancel, cancel)) {
        _coverUploadCancel = null;
      }
    }
  }

  /// Saves a generated DiceBear avatar URL.
  Future<void> saveDicebearAvatar(String url) async {
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return;
    }
    state = state.copyWith(savingAvatar: true);
    try {
      final updated = await _api.users.updateMe({'avatar': url});
      if (!ref.mounted) return;
      await ref.read(sessionControllerProvider.notifier).profileUpdated(updated);
      _profileCache.patch(username, (p) => p.copyWith(avatar: url));
      state = state.copyWith(
        profile: state.profile?.copyWith(avatar: url),
        savingAvatar: false,
      );
      ref.read(toastsProvider).success('Avatar updated');
    } on Object {
      if (!ref.mounted) return;
      state = state.copyWith(savingAvatar: false);
      ref.read(toastsProvider).error('Failed to update avatar');
    }
  }

  /// Uploads a cropped avatar photo (`1:1`, `<=512`) and updates the profile.
  Future<void> uploadAvatarPhoto(PickedImage cropped) async {
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return;
    }
    state = state.copyWith(savingAvatar: true);
    try {
      final uploaded = await uploadProcessedImage(
        mediaApi: _api.media,
        bytes: cropped.bytes,
        filename: cropped.filename,
        folder: 'avatars',
        maxEdge: 512,
        thumbEdge: 160,
      );
      if (!ref.mounted) return;
      final avatarValue = uploaded.media.publicUrl.isNotEmpty
          ? uploaded.media.publicUrl
          : uploaded.media.key;
      final updated = await _api.users.updateMe({'avatar': avatarValue});
      if (!ref.mounted) return;
      await ref.read(sessionControllerProvider.notifier).profileUpdated(updated);
      _profileCache.patch(username, (p) => p.copyWith(avatar: avatarValue));
      state = state.copyWith(
        profile: state.profile?.copyWith(avatar: avatarValue),
        savingAvatar: false,
      );
      ref.read(toastsProvider).success('Avatar updated');
    } on Object {
      if (!ref.mounted) return;
      state = state.copyWith(savingAvatar: false);
      ref.read(toastsProvider).error('Upload failed');
    }
  }

  /// Blocks the viewed user (`POST /api/users/block/:id`).
  Future<bool> blockUser() async {
    final target = state.profile;
    if (target == null || target.id.isEmpty) return false;
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return false;
    }
    try {
      await _api.users.blockUser(target.id);
      if (!ref.mounted) return true;
      _profileCache.remove(target.username);
      ref.read(toastsProvider).success('Blocked @${target.username}');
      return true;
    } on Object {
      if (!ref.mounted) return false;
      ref.read(toastsProvider).error('Could not block user. Please try again.');
      return false;
    }
  }
}

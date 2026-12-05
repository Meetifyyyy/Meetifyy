import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/media/image_upload.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/storage/drafts_store.dart';
import '../../../core/utils/mentions.dart';
import '../../../core/utils/text_limit.dart';
import 'post_cache.dart';
import '../../../core/network/offline_guard.dart';

/// Maximum media items per post (`shared/constants/mediaLimits.js`).
const int maxPostMediaItems = 6;

/// Poll constraints (`PollEditor.jsx`).
const int minPollOptions = 2;
const int maxPollOptions = 5;
const int maxPollOptionLength = 100;

@immutable
class ComposerMediaAttachment {
  const ComposerMediaAttachment({
    required this.localId,
    required this.previewBytes,
    required this.width,
    required this.height,
    required this.filename,
    this.isVideo = false,
    this.contentType = 'image/png',
    this.uploaded,
    this.thumbUploaded,
    this.uploading = false,
    this.error,
  });

  final String localId;
  final Uint8List previewBytes;
  final int width;
  final int height;
  final String filename;
  final bool isVideo;
  final String contentType;
  final UploadedMedia? uploaded;
  final UploadedMedia? thumbUploaded;
  final bool uploading;
  final String? error;

  bool get isReady => uploaded != null && !uploading && error == null;

  ComposerMediaAttachment copyWith({
    UploadedMedia? uploaded,
    UploadedMedia? thumbUploaded,
    bool? uploading,
    String? error,
    bool clearError = false,
  }) {
    return ComposerMediaAttachment(
      localId: localId,
      previewBytes: previewBytes,
      width: width,
      height: height,
      filename: filename,
      isVideo: isVideo,
      contentType: contentType,
      uploaded: uploaded ?? this.uploaded,
      thumbUploaded: thumbUploaded ?? this.thumbUploaded,
      uploading: uploading ?? this.uploading,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

@immutable
class PostComposerState {
  const PostComposerState({
    this.isExpanded = false,
    this.content = '',
    this.media = const <ComposerMediaAttachment>[],
    this.showPoll = false,
    this.pollOptions = const <String>['', ''],
    this.submitting = false,
    this.error,
    this.draftLoaded = false,
  });

  final bool isExpanded;
  final String content;
  final List<ComposerMediaAttachment> media;
  final bool showPoll;
  final List<String> pollOptions;
  final bool submitting;
  final String? error;
  final bool draftLoaded;

  bool get hasAnyUploadInFlight => media.any((m) => m.uploading);
  bool get hasAnyUploadError => media.any((m) => m.error != null);

  List<String> get filledPollOptions => [
        for (final opt in pollOptions)
          if (opt.trim().isNotEmpty) opt.trim(),
      ];

  /// Validation message blocking poll submission, or null when valid
  /// (`PostComposer.jsx` `pollProblemOf`).
  String? get pollProblem {
    if (!showPoll) return null;
    final filled = filledPollOptions;
    if (filled.length < minPollOptions) return 'Add at least two options';
    final seen = <String>{};
    for (final text in filled) {
      final key = text.toLowerCase();
      if (!seen.add(key)) return 'Each option needs to be different';
    }
    if (pollOptions.any((o) => o.trim().length > maxPollOptionLength)) {
      return 'Poll options can be up to $maxPollOptionLength characters';
    }
    return null;
  }

  bool get isPollValid => !showPoll || pollProblem == null;

  bool get canSubmit {
    if (submitting || hasAnyUploadInFlight || hasAnyUploadError) return false;
    if (content.length > postMaxLength) return false;
    final hasText = content.trim().isNotEmpty;
    final hasMedia = media.isNotEmpty && media.every((m) => m.isReady);
    final hasValidPoll = showPoll && pollProblem == null;
    if (showPoll && !hasValidPoll) return false;
    return hasText || hasMedia || hasValidPoll;
  }

  PostComposerState copyWith({
    bool? isExpanded,
    String? content,
    List<ComposerMediaAttachment>? media,
    bool? showPoll,
    List<String>? pollOptions,
    bool? submitting,
    String? error,
    bool clearError = false,
    bool? draftLoaded,
  }) {
    return PostComposerState(
      isExpanded: isExpanded ?? this.isExpanded,
      content: content ?? this.content,
      media: media ?? this.media,
      showPoll: showPoll ?? this.showPoll,
      pollOptions: pollOptions ?? this.pollOptions,
      submitting: submitting ?? this.submitting,
      error: clearError ? null : (error ?? this.error),
      draftLoaded: draftLoaded ?? this.draftLoaded,
    );
  }
}

final postComposerFamilyProvider =
    NotifierProvider.family<PostComposerController, PostComposerState, String>(
  PostComposerController.new,
);

final postComposerProvider = postComposerFamilyProvider(PostComposerController.defaultDraftKey);

class PostComposerController extends Notifier<PostComposerState> {
  PostComposerController([this.draftKey = defaultDraftKey]);

  static const String defaultDraftKey = 'post:home';
  final String draftKey;
  Timer? _draftTimer;
  int _localCounter = 0;
  final Map<String, PostAuthor> _mentionedUsers = <String, PostAuthor>{};

  /// One key per post, kept across "try again" (Feed.jsx `postKey`).
  final SubmissionKey _submissionKey = SubmissionKey();

  MeetifyyApi get _api => ref.read(apiProvider);
  DraftsStore get _drafts => ref.read(draftsStoreProvider);
  String? get _userId => ref.read(sessionControllerProvider).user?.id;

  @override
  PostComposerState build() {
    final userId = ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    ref.onDispose(() => _draftTimer?.cancel());
    if (userId != null) {
      unawaited(Future.microtask(() => _restoreDraft(userId)));
    }
    return const PostComposerState();
  }

  Future<void> _restoreDraft(String userId) async {
    await _drafts.warm();
    if (!ref.mounted) return;
    final saved = _drafts.readSync(userId, draftKey);
    if (saved != null && !saved.isEmpty && state.content.isEmpty) {
      for (final m in saved.mentions) {
        if (m.userId.isNotEmpty && m.username.isNotEmpty) {
          _mentionedUsers[m.username.toLowerCase()] = PostAuthor(
            id: m.userId,
            username: m.username,
            displayName: m.username,
          );
        }
      }
      state = state.copyWith(
        content: saved.text,
        draftLoaded: true,
      );
    } else {
      state = state.copyWith(draftLoaded: true);
    }
  }

  void recordMention(PostAuthor user) {
    if (user.id.isEmpty || user.username.isEmpty) return;
    _mentionedUsers[user.username.toLowerCase()] = user;
    _scheduleDraftSave(state.content);
  }

  void expand({bool withPoll = false}) {
    state = state.copyWith(
      isExpanded: true,
      showPoll: withPoll ? true : state.showPoll,
      clearError: true,
    );
  }

  void collapseIfEmpty() {
    if (state.submitting) return;
    if (state.content.trim().isEmpty &&
        state.media.isEmpty &&
        (!state.showPoll || state.filledPollOptions.isEmpty)) {
      state = state.copyWith(
        isExpanded: false,
        showPoll: false,
        pollOptions: const ['', ''],
        clearError: true,
      );
    }
  }

  void updateContent(String next) {
    state = state.copyWith(content: next, clearError: true);
    _scheduleDraftSave(next);
  }

  void _scheduleDraftSave(String text) {
    _draftTimer?.cancel();
    final userId = _userId;
    if (userId == null) return;
    final mentions = extractStructuredMentions(text, _mentionedUsers);
    _draftTimer = Timer(const Duration(milliseconds: 250), () {
      unawaited(
        _drafts.save(
          userId,
          draftKey,
          text,
          mentions: mentions,
          maxLength: postMaxChars,
        ),
      );
    });
  }

  void togglePoll() {
    if (state.showPoll) {
      state = state.copyWith(
        showPoll: false,
        pollOptions: const ['', ''],
        clearError: true,
      );
    } else {
      state = state.copyWith(
        isExpanded: true,
        showPoll: true,
        pollOptions: state.pollOptions.length >= 2
            ? state.pollOptions
            : const ['', ''],
        clearError: true,
      );
    }
  }

  void updatePollOption(int index, String value) {
    if (index < 0 || index >= state.pollOptions.length) return;
    final next = [...state.pollOptions];
    next[index] = value.length <= maxPollOptionLength
        ? value
        : value.substring(0, maxPollOptionLength);
    state = state.copyWith(pollOptions: next, clearError: true);
  }

  void addPollOption() {
    if (state.pollOptions.length >= maxPollOptions) return;
    state = state.copyWith(
      pollOptions: [...state.pollOptions, ''],
      clearError: true,
    );
  }

  void removePollOption(int index) {
    if (state.pollOptions.length <= minPollOptions) return;
    if (index < 0 || index >= state.pollOptions.length) return;
    final next = [...state.pollOptions]..removeAt(index);
    state = state.copyWith(pollOptions: next, clearError: true);
  }

  /// Picks an image and starts its background upload (`PostComposer.jsx`).
  Future<void> pickAndAttachImage({ImageSource source = ImageSource.gallery}) async {
    if (ref.read(offlineGuardProvider).refuseOffline()) return;
    if (state.media.length >= maxPostMediaItems) {
      state = state.copyWith(
        error: 'You can attach up to $maxPostMediaItems media items per post.',
      );
      return;
    }
    try {
      final picked = await ref.read(imagePickerProvider)(source);
      if (picked == null || !ref.mounted) return;
      if (picked.bytes.lengthInBytes > maxPostImageBytes) {
        state = state.copyWith(error: postImageTooLargeMessage);
        return;
      }
      if (state.media.length >= maxPostMediaItems) {
        state = state.copyWith(
          error: 'You can attach up to $maxPostMediaItems media items per post.',
        );
        return;
      }
      _localCounter++;
      final localId = 'composer-media-$_localCounter';
      final item = ComposerMediaAttachment(
        localId: localId,
        previewBytes: picked.bytes,
        width: picked.width,
        height: picked.height,
        filename: picked.filename,
        contentType: picked.contentType,
        uploading: true,
      );
      state = state.copyWith(
        isExpanded: true,
        media: [...state.media, item],
        clearError: true,
      );
      await _uploadItem(localId);
    } on ImageUploadException catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(error: e.message);
    }
  }

  /// Picks a video and starts its background upload (`PostComposer.jsx`).
  Future<void> pickAndAttachVideo({ImageSource source = ImageSource.gallery}) async {
    if (ref.read(offlineGuardProvider).refuseOffline()) return;
    if (state.media.length >= maxPostMediaItems) {
      state = state.copyWith(
        error: 'You can attach up to $maxPostMediaItems media items per post.',
      );
      return;
    }
    try {
      final picked = await ref.read(videoPickerProvider)(source);
      if (picked == null || !ref.mounted) return;
      if (state.media.length >= maxPostMediaItems) {
        state = state.copyWith(
          error: 'You can attach up to $maxPostMediaItems media items per post.',
        );
        return;
      }
      _localCounter++;
      final localId = 'composer-media-$_localCounter';
      final item = ComposerMediaAttachment(
        localId: localId,
        previewBytes: picked.bytes,
        width: 1280,
        height: 720,
        filename: picked.filename,
        isVideo: true,
        contentType: picked.contentType,
        uploading: true,
      );
      state = state.copyWith(
        isExpanded: true,
        media: [...state.media, item],
        clearError: true,
      );
      await _uploadItem(localId);
    } on ImageUploadException catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(error: e.message);
    }
  }

  Future<void> retryMediaUpload(String localId) async {
    final index = state.media.indexWhere((m) => m.localId == localId);
    if (index < 0) return;
    final current = state.media[index];
    final updated = [...state.media];
    updated[index] = current.copyWith(uploading: true, clearError: true);
    state = state.copyWith(media: updated, clearError: true);
    await _uploadItem(localId);
  }

  Future<void> _uploadItem(String localId) async {
    final index = state.media.indexWhere((m) => m.localId == localId);
    if (index < 0) return;
    final item = state.media[index];
    try {
      final UploadedMedia mainMedia;
      UploadedMedia? thumbMedia;
      if (item.isVideo) {
        mainMedia = await _api.media.uploadWithFallback(
          item.previewBytes,
          filename: item.filename,
          contentType: item.contentType,
          folder: 'posts',
        );
      } else {
        final result = await uploadProcessedImage(
          mediaApi: _api.media,
          bytes: item.previewBytes,
          filename: item.filename,
          contentType: item.contentType,
          folder: 'posts',
          maxEdge: 1440,
          thumbEdge: 400,
          maxBytes: maxPostImageBytes,
        );
        mainMedia = result.media;
        thumbMedia = result.thumbMedia;
      }
      if (!ref.mounted) return;
      final currentIndex = state.media.indexWhere((m) => m.localId == localId);
      if (currentIndex < 0) {
        unawaited(_api.media.discard(mainMedia.key).catchError((Object _) {}));
        return;
      }
      final next = [...state.media];
      next[currentIndex] = next[currentIndex].copyWith(
        uploaded: mainMedia,
        thumbUploaded: thumbMedia,
        uploading: false,
        clearError: true,
      );
      state = state.copyWith(media: next);
    } on Object catch (error) {
      if (!ref.mounted) return;
      final currentIndex = state.media.indexWhere((m) => m.localId == localId);
      if (currentIndex < 0) return;
      final next = [...state.media];
      next[currentIndex] = next[currentIndex].copyWith(
        uploading: false,
        error: error is ImageUploadException
            ? error.message
            : 'Upload failed. Tap to retry.',
      );
      state = state.copyWith(media: next);
    }
  }

  void removeMedia(String localId) {
    final index = state.media.indexWhere((m) => m.localId == localId);
    if (index < 0) return;
    final removed = state.media[index];
    if (removed.uploaded != null) {
      unawaited(_api.media.discard(removed.uploaded!.key).catchError((Object _) {}));
    }
    final next = [...state.media]..removeAt(index);
    state = state.copyWith(media: next, clearError: true);
  }

  /// Submits the post (`PostComposer.jsx` `handleSubmit`).
  Future<Post?> submitPost({String? communityId}) async {
    if (!state.canSubmit) return null;
    if (ref.read(offlineGuardProvider).refuseOffline()) {
      return null;
    }

    state = state.copyWith(submitting: true, clearError: true);

    try {
      final mediaKeys = [
        for (final item in state.media)
          if (item.uploaded != null) item.uploaded!.key,
      ];
      final pollOpts = state.showPoll ? state.filledPollOptions : null;
      final trimmed = state.content.trim();
      final mentions = extractStructuredMentions(trimmed, _mentionedUsers);
      final poll = pollOpts != null && pollOpts.length >= minPollOptions
          ? (question: trimmed, options: pollOpts)
          : null;
      final key = _submissionKey.keyFor({
        'text': trimmed,
        'mediaKeys': mediaKeys,
        'mentions': [for (final m in mentions) m.toJson()],
        'communityId': communityId,
        'poll': poll == null ? null : [poll.question, ...poll.options],
      });

      final created = await _api.posts.createPost(
        text: trimmed,
        mediaKeys: mediaKeys.isEmpty ? null : mediaKeys,
        mentions: mentions.isEmpty ? null : mentions,
        communityId: communityId,
        poll: poll,
        idempotencyKey: key,
      );
      _submissionKey.done();

      if (!ref.mounted) return created;
      ref.read(postCacheControllerProvider).put(created);
      if (communityId == null || communityId.isEmpty) {
        ref.read(newlyCreatedPostsProvider.notifier).prepend(created.id);
      }
      _draftTimer?.cancel();
      _mentionedUsers.clear();
      await _drafts.clearDraft(_userId, draftKey);

      state = const PostComposerState(
        isExpanded: false,
        draftLoaded: true,
      );
      ref.read(toastsProvider).success('Post published');
      return created;
    } on ApiFailure catch (failure) {
      if (!ref.mounted) return null;
      state = state.copyWith(
        submitting: false,
        error: failure.message.isNotEmpty
            ? failure.message
            : 'Could not publish post. Please try again.',
      );
      return null;
    }
  }
}

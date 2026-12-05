import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/network/api_provider.dart';

/// Paginated state for the shared Chat Media Gallery (`?page=gallery`).
@immutable
class ConversationMediaState {
  const ConversationMediaState({
    this.items = const <ConversationMediaItem>[],
    this.nextCursor,
    this.loading = false,
    this.loadingMore = false,
    this.error,
    this.errorIsConnection = false,
  });

  final List<ConversationMediaItem> items;
  final String? nextCursor;
  final bool loading;
  final bool loadingMore;
  final String? error;

  /// [error] is a lost connection (not a server answer): shown as offline.
  final bool errorIsConnection;

  bool get hasMore => nextCursor != null && nextCursor!.isNotEmpty;

  ConversationMediaState copyWith({
    List<ConversationMediaItem>? items,
    String? nextCursor,
    bool clearCursor = false,
    bool? loading,
    bool? loadingMore,
    String? error,
    bool errorIsConnection = false,
    bool clearError = false,
  }) =>
      ConversationMediaState(
        items: items ?? this.items,
        nextCursor: clearCursor ? null : (nextCursor ?? this.nextCursor),
        loading: loading ?? this.loading,
        loadingMore: loadingMore ?? this.loadingMore,
        error: clearError ? null : (error ?? this.error),
        errorIsConnection: clearError ? false : (error != null ? errorIsConnection : this.errorIsConnection),
      );
}

final conversationMediaProvider = NotifierProvider.autoDispose
    .family<ConversationMediaController, ConversationMediaState, String>(
  ConversationMediaController.new,
);

/// Unified chronological photo + video grid loader (`GET /api/messages/:id/media`).
class ConversationMediaController extends Notifier<ConversationMediaState> {
  ConversationMediaController(this.conversationId);

  final String conversationId;

  MeetifyyApi get _api => ref.read(apiProvider);

  @override
  ConversationMediaState build() {
    if (conversationId.isNotEmpty && !conversationId.startsWith('draft_')) {
      unawaited(Future.microtask(refresh));
    }
    return ConversationMediaState(
      loading: conversationId.isNotEmpty && !conversationId.startsWith('draft_'),
    );
  }

  Future<void> refresh() async {
    if (conversationId.isEmpty || conversationId.startsWith('draft_')) return;
    // A failure on screen stays up while it is retried: no spinner between.
    if (state.items.isEmpty && state.error == null) {
      state = state.copyWith(loading: true, clearError: true);
    }
    try {
      final page = await _api.messages.getConversationMedia(conversationId, limit: 30);
      if (!ref.mounted) return;
      state = ConversationMediaState(
        items: page.items,
        nextCursor: page.nextCursor,
        loading: false,
      );
    } on ApiFailure catch (err) {
      if (!ref.mounted) return;
      state = state.copyWith(
        loading: false,
        error: err.message.isNotEmpty ? err.message : 'Could not load shared media',
        errorIsConnection: isConnectionFailure(err),
      );
    }
  }

  Future<void> loadMore() async {
    final cursor = state.nextCursor;
    if (cursor == null || cursor.isEmpty || state.loadingMore || state.loading) {
      return;
    }
    state = state.copyWith(loadingMore: true, clearError: true);
    try {
      final page = await _api.messages.getConversationMedia(
        conversationId,
        before: cursor,
        limit: 30,
      );
      if (!ref.mounted) return;
      final existingIds = <String>{for (final item in state.items) item.messageId};
      final merged = <ConversationMediaItem>[
        ...state.items,
        for (final item in page.items)
          if (existingIds.add(item.messageId)) item,
      ];
      state = state.copyWith(
        items: List<ConversationMediaItem>.unmodifiable(merged),
        nextCursor: page.nextCursor,
        clearCursor: page.nextCursor == null,
        loadingMore: false,
      );
    } on ApiFailure catch (err) {
      if (!ref.mounted) return;
      state = state.copyWith(
        loadingMore: false,
        error: err.message.isNotEmpty ? err.message : 'Could not load more media',
      );
    }
  }
}

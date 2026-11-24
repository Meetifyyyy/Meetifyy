import '../api_client.dart';
import '../models/post_models.dart';
import '../transport/json_reader.dart';
import '../transport/request_flags.dart';

/// `/api/posts/*` (`core/api/endpoints.js` `postsApi`).
class PostsApi {
  PostsApi(this._client);

  final ApiClient _client;

  /// `GET /api/posts/feed`: cursor-paginated main feed.
  Future<FeedPage> getFeed({
    int limit = 20,
    String? cursor,
    String? communityId,
  }) =>
      _client.get(
        '/api/posts/feed',
        FeedPage.fromJson,
        query: {
          'limit': '$limit',
          if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
          if (communityId != null && communityId.isNotEmpty) 'communityId': communityId,
        },
      );

  /// `GET /api/posts/user/:username`: cursor-paginated user posts.
  Future<FeedPage> getUserPosts(
    String username, {
    int limit = 10,
    String? cursor,
  }) =>
      _client.get(
        '/api/posts/user/${Uri.encodeComponent(username)}',
        FeedPage.fromJson,
        query: {
          'limit': '$limit',
          if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
        },
      );

  /// `GET /api/posts/:id`: full post with embedded first page of comments.
  Future<Post> getPostById(String postId) => _client.get(
        '/api/posts/${Uri.encodeComponent(postId)}',
        Post.fromJson,
      );

  /// `POST /api/posts`: creates a new post. Pass the composer's
  /// [SubmissionKey] key as [idempotencyKey] so a retry is not a second post.
  Future<Post> createPost({
    required String text,
    List<String>? mediaKeys,
    List<PostMention>? mentions,
    String? communityId,
    ({String question, List<String> options})? poll,
    String? idempotencyKey,
  }) =>
      _client.post(
        '/api/posts',
        Post.fromJson,
        body: {
          'text': text,
          if (mediaKeys != null && mediaKeys.isNotEmpty) 'mediaKeys': mediaKeys,
          if (mentions != null && mentions.isNotEmpty)
            'mentions': [for (final m in mentions) m.toJson()],
          if (communityId != null && communityId.isNotEmpty) 'communityId': communityId,
          if (poll != null)
            'poll': {
              'question': poll.question,
              'options': poll.options,
            },
        },
        flags: RequestFlags(idempotent: true, idempotencyKey: idempotencyKey),
      );

  /// `DELETE /api/posts/:id`: 12 s deadline (`endpoints.js:153`).
  Future<void> deletePost(String postId) => _client.delete(
        '/api/posts/${Uri.encodeComponent(postId)}',
        ApiClient.ignoreBody,
        flags: const RequestFlags(timeout: Duration(seconds: 12)),
      );

  /// `POST /api/posts/:id/like`.
  Future<LikeResult> likePost(String postId) => _client.post(
        '/api/posts/${Uri.encodeComponent(postId)}/like',
        LikeResult.fromJson,
      );

  /// `POST /api/posts/:id/unlike`.
  Future<LikeResult> unlikePost(String postId) => _client.post(
        '/api/posts/${Uri.encodeComponent(postId)}/unlike',
        LikeResult.fromJson,
      );

  /// `POST /api/posts/:id/vote`: votes by option id (`useVotePoll.js`).
  Future<PostPoll?> voteInPoll(String postId, {required String optionId}) => _client.post(
        '/api/posts/${Uri.encodeComponent(postId)}/vote',
        (data) {
          final map = JsonReader.mapOrNull(data);
          final pollMap = JsonReader.mapOrNull(map?['poll']) ?? map;
          if (pollMap == null || pollMap['options'] is! List) return null;
          return PostPoll.fromJson(pollMap);
        },
        body: {'optionId': optionId},
      );

  /// `POST /api/posts/:id/bookmark`.
  Future<void> bookmarkPost(String postId) => _client.post(
        '/api/posts/${Uri.encodeComponent(postId)}/bookmark',
        ApiClient.ignoreBody,
      );

  /// `DELETE /api/posts/:id/bookmark`.
  Future<void> unbookmarkPost(String postId) => _client.delete(
        '/api/posts/${Uri.encodeComponent(postId)}/bookmark',
        ApiClient.ignoreBody,
      );

  /// `GET /api/posts/bookmarks`.
  Future<FeedPage> getBookmarks({int limit = 20, String? cursor}) => _client.get(
        '/api/posts/bookmarks',
        FeedPage.fromJson,
        query: {
          'limit': '$limit',
          if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
        },
      );

  /// `GET /api/posts/:id/comments`: loads additional comment pages beyond the
  /// first page embedded in [getPostById].
  Future<CommentsPage> getComments(
    String postId, {
    int limit = 20,
    String? cursor,
  }) =>
      _client.get(
        '/api/posts/${Uri.encodeComponent(postId)}/comments',
        (data) => CommentsPage.fromJson(data, postId: postId),
        query: {
          'limit': '$limit',
          if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
        },
      );

  /// `POST /api/posts/:id/comments`.
  Future<Comment> addComment(
    String postId, {
    required String text,
    String? parentId,
    List<PostMention>? mentions,
    String? idempotencyKey,
  }) =>
      _client.post(
        '/api/posts/${Uri.encodeComponent(postId)}/comments',
        (data) => Comment.fromJson(data, fallbackPostId: postId),
        body: {
          'text': text,
          'parentId': parentId,
          if (mentions != null && mentions.isNotEmpty)
            'mentions': [for (final m in mentions) m.toJson()],
        },
        flags: RequestFlags(idempotent: true, idempotencyKey: idempotencyKey),
      );

  /// `POST /api/posts/comments/:id/like`.
  Future<LikeResult> likeComment(String commentId) => _client.post(
        '/api/posts/comments/${Uri.encodeComponent(commentId)}/like',
        LikeResult.fromJson,
      );

  /// `POST /api/posts/comments/:id/unlike`.
  Future<LikeResult> unlikeComment(String commentId) => _client.post(
        '/api/posts/comments/${Uri.encodeComponent(commentId)}/unlike',
        LikeResult.fromJson,
      );

  /// `DELETE /api/posts/comments/:id`.
  Future<void> deleteComment(String commentId) => _client.delete(
        '/api/posts/comments/${Uri.encodeComponent(commentId)}',
        ApiClient.ignoreBody,
      );
}

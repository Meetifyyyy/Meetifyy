import '../api_client.dart';
import '../models/post_models.dart';
import '../transport/request_flags.dart';

/// `/api/share/*` and `/api/link-preview` (`core/api/endpoints.js` `shareApi` + `linkPreviewApi`).
class ShareApi {
  ShareApi(this._client);

  final ApiClient _client;

  /// `GET /api/share/post/:id`: unauthenticated public view of a shared post.
  Future<PublicSharedPost> getPublicPost(String postId) => _client.get(
        '/api/share/post/${Uri.encodeComponent(postId)}',
        PublicSharedPost.fromResponse,
        flags: const RequestFlags(public: true),
      );

  /// `GET /api/link-preview?url=...`: Open Graph metadata via backend proxy.
  Future<PostLinkPreview> getLinkPreview(String url) => _client.get(
        '/api/link-preview',
        PostLinkPreview.fromJson,
        query: {'url': url},
      );
}

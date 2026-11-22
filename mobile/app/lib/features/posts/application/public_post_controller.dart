import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/network/api_provider.dart';

/// Loads a public shared post (`GET /api/share/post/:id`) for signed-out
/// visitors (`features/posts/pages/PublicPostPage.jsx`).
final publicPostProvider =
    FutureProvider.autoDispose.family<PublicSharedPost, String>((ref, postId) async {
  return ref.watch(apiProvider).share.getPublicPost(postId);
});

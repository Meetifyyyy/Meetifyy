import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Requests to take the Home feed back to its top (feedScrollMemory.js
/// `requestFeedTop`): the header's and the drawer's wordmark. Home listens and
/// scrolls; each request is a new number.
final feedTopProvider = NotifierProvider<FeedTopRequests, int>(FeedTopRequests.new);

class FeedTopRequests extends Notifier<int> {
  @override
  int build() => 0;

  void request() => state++;
}

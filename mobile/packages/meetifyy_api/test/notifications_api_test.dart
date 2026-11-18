import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

void main() {
  late FakeAdapter adapter;
  late MeetifyyApi api;

  setUp(() {
    adapter = FakeAdapter((o) => jsonResponse(404, {}));
    api = MeetifyyApi(
      ApiClient(
        config: ApiConfig(baseUrl: Uri.parse('https://api.example.test'), userAgent: 'Meetifyy/2.0.0 (Android)'),
        credentials: MemoryCredentials(tokens('a1', life: const Duration(hours: 1))),
        adapter: adapter,
        clock: () => epoch,
      ),
      clock: () => epoch,
    );
  });

  test('the unread count is read with the bearer token', () async {
    adapter.handler = (o) => jsonResponse(200, {'count': 7});
    expect(await api.notifications.unreadCount(), 7);
    final sent = adapter.requests.single;
    expect(sent.path, '/api/notifications/unread-count');
    expect(sent.headers['Authorization'], 'Bearer a1');
  });

  test('a missing count reads as none; a wrong shape is a decode failure', () async {
    adapter.handler = (o) => jsonResponse(200, <String, Object?>{});
    expect(await api.notifications.unreadCount(), 0);
    adapter.handler = (o) => jsonResponse(200, [1, 2]);
    await expectLater(api.notifications.unreadCount(), throwsA(isA<DecodeFailure>()));
  });
}

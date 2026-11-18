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
        credentials: MemoryCredentials(tokens('a1')),
        adapter: adapter,
        clock: () => epoch,
      ),
      clock: () => epoch,
    );
  });

  test('my communities are normalised as the web does', () async {
    adapter.handler = (o) => jsonResponse(200, [
          {'id': 'c1', 'name': 'Design Club', 'avatarKey': 'community-icons/d.webp', 'color': '#ff7a59'},
          {'id': 'c2', 'name': 'Football', 'avatar': 'communities/f.webp', 'isJoined': false},
        ]);
    final mine = await api.communities.mine();
    expect(adapter.requests.single.path, '/api/communities/mine');
    expect(mine.map((c) => c.id), ['c1', 'c2']);
    expect(mine[0].avatar, 'community-icons/d.webp');
    expect(mine[0].color, '#ff7a59');
    expect(mine[1].avatar, 'communities/f.webp');
    expect(mine[1].isJoined, isFalse);
  });

  test('a body that is not a list reads as no communities', () async {
    adapter.handler = (o) => jsonResponse(200, {'communities': <Object?>[]});
    expect(await api.communities.mine(), isEmpty);
  });
}

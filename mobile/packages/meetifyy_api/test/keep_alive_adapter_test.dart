import 'package:dio/io.dart';
import 'package:meetifyy_api/src/transport/keep_alive_adapter.dart';
import 'package:test/test.dart';

void main() {
  test('connections stay open 15 s between requests, not Dio\'s 3 s (S6)', () {
    final adapter = keepAliveAdapter() as IOHttpClientAdapter;
    final client = adapter.createHttpClient!();
    addTearDown(() => client.close(force: true));
    expect(client.idleTimeout, const Duration(seconds: 15));
  });
}

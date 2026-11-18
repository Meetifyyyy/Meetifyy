import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

typedef FakeHandler = FutureOr<ResponseBody> Function(RequestOptions options);

/// Answers requests in-process and records them.
class FakeAdapter implements HttpClientAdapter {
  FakeAdapter(this.handler);

  FakeHandler handler;
  final requests = <RequestOptions>[];

  /// Requests to [path], in order.
  List<RequestOptions> to(String path) => requests.where((r) => r.path == path).toList();

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody jsonResponse(int status, Object? body, {Map<String, List<String>> headers = const {}}) =>
    ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
        ...headers,
      },
    );

/// Credentials in memory, with a log of what happened to them.
class MemoryCredentials implements SessionCredentials {
  MemoryCredentials([this.tokens]);

  SessionTokens? tokens;
  final log = <String>[];

  @override
  Future<SessionTokens?> read() async => tokens;

  @override
  Future<void> save(SessionTokens value) async {
    log.add('save:${value.accessToken}');
    tokens = value;
  }

  @override
  Future<void> clear() async {
    log.add('clear');
    tokens = null;
  }
}

final epoch = DateTime.utc(2026, 11, 18, 12);

SessionTokens tokens(String access, {String refresh = 'r1', String? sessionId = 's1', Duration life = const Duration(hours: 1)}) =>
    SessionTokens(accessToken: access, accessExpiresAt: epoch.add(life), refreshToken: refresh, sessionId: sessionId);

Map<String, Object?> sessionBody(String access, String refresh, {String sessionId = 's2', Map<String, Object?>? user}) => {
      'accessToken': access,
      'refreshToken': refresh,
      'expiresIn': 3600,
      'sessionId': sessionId,
      'csrfToken': 'ignored-by-native',
      'user': ?user,
    };

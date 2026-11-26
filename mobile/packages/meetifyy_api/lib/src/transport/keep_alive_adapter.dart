import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

/// How long an idle connection stays open for the next request (dart:io's
/// own default). Dio's adapter lowers it to 3 s, so a screen that makes
/// requests a few seconds apart paid a fresh TCP + TLS handshake almost
/// every time.
const keepAliveIdle = Duration(seconds: 15);

/// The adapter every client of the app uses (spike S6, 2026-11-26). Measured
/// on the I2208 against the dev API: one request p50 222 ms with Dio's
/// default, 150 ms with Cronet, 90 ms with this; four at once 285, 192 and
/// 149 ms. Cronet was not adopted: keeping the connection is the whole gain,
/// and it would change TLS and proxy behaviour (D-007).
HttpClientAdapter keepAliveAdapter() =>
    IOHttpClientAdapter(createHttpClient: () => HttpClient()..idleTimeout = keepAliveIdle);

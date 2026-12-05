import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../config/app_config.dart';
import 'sentry_scrub.dart';

/// Whether this build reports to Sentry, and how (the website's rules,
/// frontend/src/shared/lib/sentryOptions.js, for the app):
///
///  - no DSN: off, and the app runs exactly as without Sentry;
///  - MEETIFYY_SENTRY_ENVIRONMENT, when set, must equal the build's own
///    environment, or Sentry stays off: a development build can never report
///    as production, nor the reverse;
///  - the project is `meetifyy-android` (D-025: the Capacitor app's), the
///    release `meetifyy-android@<version>+<commit>` (docs/OBSERVABILITY.md).
@immutable
class SentrySetup {
  const SentrySetup({required this.dsn, required this.environment, required this.release});

  final String dsn;
  final String environment;
  final String release;

  /// The setup for [config], or null with [reason] saying why it is off.
  static SentrySetup? decide(AppConfig config, {String? version, String commit = '', void Function(String reason)? off}) {
    final dsn = config.sentryDsn;
    if (dsn == null) {
      off?.call('no MEETIFYY_SENTRY_DSN');
      return null;
    }
    final environment = config.environment.name;
    final expected = config.sentryEnvironment;
    if (expected.isNotEmpty && expected != environment) {
      off?.call('MEETIFYY_SENTRY_ENVIRONMENT ($expected) does not match MEETIFYY_ENV ($environment)');
      return null;
    }
    final release = 'meetifyy-android@${version == null || version.isEmpty ? 'unknown' : version}'
        '${commit.isEmpty ? '' : '+$commit'}';
    return SentrySetup(dsn: dsn.toString(), environment: environment, release: release);
  }
}

/// Crash and error reporting for the whole app.
///
/// [installEarly] runs first thing in bootstrap: from then on every uncaught
/// error (Flutter's, the platform dispatcher's) is held. [start] runs after
/// the first frame (as the Capacitor app starts Sentry once the first screen
/// is up, docs/OBSERVABILITY.md: never on the launch path) and delivers what
/// was held. Native crashes and ANRs are reported by the native SDK from its
/// start on; a native crash is written to disk and sent on the next launch.
abstract final class ErrorReporting {
  static const _maxHeld = 30;
  static final List<(Object, StackTrace?)> _held = [];
  static bool _live = false;

  /// Tags set before Sentry started; applied once it has.
  static final Map<String, String> _pendingTags = {};

  /// The route on screen, for the `feature` tag (set by the router).
  static String Function()? currentPath;

  /// Whether Sentry is running (for tests and the Lab).
  static bool get isLive => _live;

  static void installEarly() {
    final presentError = FlutterError.onError;
    FlutterError.onError = (details) {
      presentError?.call(details);
      _capture(details.exception, details.stack);
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      _capture(error, stack);
      // Handled: logged and reported, the app carries on.
      return true;
    };
    // Release and profile: the shipped app's error screens instead of the
    // grey box (debug keeps Flutter's red one, which names the problem).
    if (!kDebugMode) ErrorWidget.builder = errorWidgetFor;
  }

  /// Reports [error] (held until Sentry has started). Safe to call anywhere.
  static void report(Object error, [StackTrace? stack]) => _capture(error, stack);

  static void _capture(Object error, StackTrace? stack) {
    if (isNoise(error)) return;
    // Once Sentry runs, its own integrations capture uncaught errors (they
    // wrap these handlers), so capturing here as well would send each twice.
    if (_live) return;
    if (_held.length < _maxHeld) _held.add((error, stack));
  }

  /// Errors that say nothing about the code: the device lost its connection,
  /// a request timed out or was cancelled (already shown to the person as
  /// such). The website ignores the same kinds.
  static bool isNoise(Object error) {
    // (The API client turns its own transport failures into ApiFailures that
    // screens handle; these are what can still escape.)
    return error is SocketException || error is HttpException || error is TimeoutException;
  }

  /// Starts Sentry for [setup] and hands over everything held since boot.
  static Future<void> start(SentrySetup setup) async {
    if (_live) return;
    try {
      await SentryFlutter.init((options) {
        options
          ..dsn = setup.dsn
          ..environment = setup.environment
          ..release = setup.release
          ..sendDefaultPii = false
          ..attachScreenshot = false
          ..attachViewHierarchy = false
          ..maxBreadcrumbs = 50
          ..enableAutoSessionTracking = true;
        options.beforeBreadcrumb = (crumb, hint) => SentryScrub.scrubBreadcrumb(crumb);
        options.beforeSend = (event, hint) {
            final Object? thrown = event.throwable;
            if (thrown != null && isNoise(thrown)) return null;
            event.tags = {
              ...?event.tags,
              'app': 'android',
              'feature': event.tags?['feature'] ?? SentryScrub.featureFromPath(currentPath?.call()),
            };
            return SentryScrub.scrubEvent(event);
        };
        // Recorded sessions would capture what people read and type on a
        // social app. Not enabled (as on the website).
        options.replay
          ..sessionSampleRate = 0
          ..onErrorSampleRate = 0;
      });
      _live = true;
    } catch (error) {
      debugPrint('[sentry] start failed; continuing without it: $error');
      return;
    }
    _pendingTags.forEach(_applyTag);
    final held = List.of(_held);
    _held.clear();
    for (final (error, stack) in held) {
      unawaited(Sentry.captureException(error, stackTrace: stack));
    }
  }

  /// A tag on every event. Kept until Sentry starts; never throws.
  static void setTag(String key, String value) {
    _pendingTags[key] = value;
    if (_live) _applyTag(key, value);
  }

  static void _applyTag(String key, String value) {
    try {
      final done = Sentry.configureScope((scope) => scope.setTag(key, value));
      if (done is Future<void>) unawaited(done);
    } catch (error) {
      debugPrint('[sentry] tag $key failed: $error');
    }
  }

  /// A breadcrumb (no event). Dropped when Sentry is not running; never throws.
  static void breadcrumb(String message, {String category = 'app'}) {
    if (!_live) return;
    try {
      unawaited(Sentry.addBreadcrumb(Breadcrumb(message: message, category: category)));
    } catch (error) {
      debugPrint('[sentry] breadcrumb failed: $error');
    }
  }

  /// The signed-in account's internal id on every event (nothing else of it).
  static void setUser(String? id) {
    if (!_live) return;
    final done = Sentry.configureScope((scope) => scope.setUser(id == null ? null : SentryUser(id: id)));
    if (done is Future<void>) unawaited(done);
  }

  /// What replaces a widget that failed to build, in release and profile
  /// builds: set by [installEarly]; the screen itself is chosen by size.
  static Widget Function(FlutterErrorDetails details) errorWidgetFor = (details) => const SizedBox.shrink();
}

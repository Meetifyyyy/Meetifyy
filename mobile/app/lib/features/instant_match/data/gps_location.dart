import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const MethodChannel _locationChannel = MethodChannel('app.meetifyy/location');

@immutable
class GpsCoordinates {
  const GpsCoordinates({required this.latitude, required this.longitude});

  final double latitude;
  final double longitude;

  Map<String, double> toJson() => {
        'latitude': latitude,
        'longitude': longitude,
      };
}

class GpsLocationException implements Exception {
  const GpsLocationException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

typedef GpsLocationFetcher = Future<GpsCoordinates> Function({
  Duration timeout,
});

/// Overridable native GPS fetcher (`LocationChannel.kt`, `app.meetifyy/location`).
final gpsLocationFetcherProvider = Provider<GpsLocationFetcher>(
  (_) => fetchNativeCurrentLocation,
);

Future<GpsCoordinates> fetchNativeCurrentLocation({
  Duration timeout = const Duration(seconds: 8),
}) async {
  try {
    final result = await _locationChannel.invokeMapMethod<String, Object?>(
      'getCurrentPosition',
      {'timeoutMs': timeout.inMilliseconds},
    );
    final lat = result?['latitude'];
    final lng = result?['longitude'];
    if (lat is num && lng is num) {
      return GpsCoordinates(
        latitude: lat.toDouble(),
        longitude: lng.toDouble(),
      );
    }
    throw const GpsLocationException(
      'UNAVAILABLE',
      "Couldn't determine your current location.",
    );
  } on PlatformException catch (e) {
    final msg = switch (e.code) {
      'PERMISSION_DENIED' =>
        'Allow location access to match with students nearby.',
      'LOCATION_DISABLED' => 'Turn on device location to use proximity matching.',
      'TIMEOUT' => "Couldn't get your location in time.",
      // The platform's own text is technical; never shown.
      _ => "Couldn't determine your current location.",
    };
    throw GpsLocationException(e.code, msg);
  } on MissingPluginException {
    throw const GpsLocationException(
      'UNAVAILABLE',
      'Location is not available on this device.',
    );
  }
}

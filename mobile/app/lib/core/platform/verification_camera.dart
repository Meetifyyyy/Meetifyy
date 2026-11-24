import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Modes supported by the native verification camera (`VerificationCameraCapture.jsx`).
enum VerificationCaptureMode {
  selfie('selfie'),
  id('id');

  const VerificationCaptureMode(this.wireValue);
  final String wireValue;
}

/// Error thrown when native live camera capture fails.
class VerificationCameraException implements Exception {
  const VerificationCameraException({
    required this.code,
    required this.message,
  });

  final String code;
  final String message;

  bool get isPermissionDenied => code == 'PERMISSION_DENIED';

  @override
  String toString() => 'VerificationCameraException($code): $message';
}

/// Native live-camera capture bridge (`app.meetifyy/verification_camera`).
///
/// Injectable via [verificationCameraProvider] so widget tests can mock live
/// captures and error states cleanly without platform channels.
abstract class VerificationCameraService {
  /// Opens the native live camera in [mode] and returns captured JPEG bytes,
  /// or `null` if the user closed/cancelled the camera.
  Future<Uint8List?> capture(VerificationCaptureMode mode);

  /// Opens the app's Android Settings page so the user can re-enable camera access.
  Future<bool> openAppSettings();
}

class MethodChannelVerificationCamera implements VerificationCameraService {
  const MethodChannelVerificationCamera();

  static const MethodChannel _channel = MethodChannel('app.meetifyy/verification_camera');

  @override
  Future<Uint8List?> capture(VerificationCaptureMode mode) async {
    try {
      final result = await _channel.invokeMethod<Uint8List>('capture', {
        'mode': mode.wireValue,
      });
      return result;
    } on PlatformException catch (e) {
      final code = e.code;
      final message = _mapCameraError(code, e.message);
      throw VerificationCameraException(code: code, message: message);
    } on MissingPluginException {
      throw const VerificationCameraException(
        code: 'UNAVAILABLE',
        message: 'Unable to access the camera. Check that a camera is connected and try again.',
      );
    }
  }

  @override
  Future<bool> openAppSettings() async {
    try {
      return (await _channel.invokeMethod<bool>('openAppSettings')) ?? false;
    } on Object {
      return false;
    }
  }

  static String _mapCameraError(String code, String? rawMessage) {
    switch (code) {
      case 'PERMISSION_DENIED':
        return 'Camera access is off for Meetifyy. Allow it in your phone’s Settings → Apps → Meetifyy → Permissions, then retry.';
      case 'NO_CAMERA':
        return 'No camera was found on this device.';
      case 'CAMERA_IN_USE':
        return 'The camera could not start. It may already be in use by another application or browser tab.';
      case 'CAPTURE_FAILED':
        return 'Failed to process captured image. Please try again.';
      default:
        if (rawMessage != null && rawMessage.trim().isNotEmpty) return rawMessage.trim();
        return 'Unable to access the camera. Check that a camera is connected and try again.';
    }
  }
}

final verificationCameraProvider = Provider<VerificationCameraService>(
  (ref) => const MethodChannelVerificationCamera(),
);

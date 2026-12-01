import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Keeps the screen on while the app is in the foreground (Android:
/// `ScreenChannel.kt`, FLAG_KEEP_SCREEN_ON). Elsewhere it does nothing.
abstract final class ScreenAwake {
  static const channel = MethodChannel('pe.esquinita/screen');

  static Future<void> keepOn({required bool on}) async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await channel.invokeMethod<void>('keepOn', {'on': on});
    } on PlatformException catch (e) {
      debugPrint('ScreenAwake.keepOn: $e');
    } on MissingPluginException {
      // Widget tests without the channel.
    }
  }
}

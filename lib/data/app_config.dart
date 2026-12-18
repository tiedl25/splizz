// app_config.dart
import 'package:flutter/foundation.dart';

class AppConfig {
  /// Exercise release-only app behavior with a debug or test build.
  static const bool simulateRelease = bool.fromEnvironment('SPLIZZ_SIMULATE_RELEASE');

  /// Use this instead of kDebugMode across your app.
  static bool get isDebug => kDebugMode && !simulateRelease;
}

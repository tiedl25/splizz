// app_config.dart
import 'package:flutter/foundation.dart';

class AppConfig {
  static const webSupabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const webSupabaseKey = String.fromEnvironment('SUPABASE_ANON_KEY');
  static const webPowerSyncUrl = String.fromEnvironment('POWERSYNC_URL');

  static void checkWebConfig() {
    if (webSupabaseUrl.isEmpty ||
        webSupabaseKey.isEmpty ||
        webPowerSyncUrl.isEmpty) {
      throw StateError(
        'Set SUPABASE_URL, SUPABASE_ANON_KEY, and POWERSYNC_URL for web.',
      );
    }
  }

  /// Exercise release-only app behavior with a debug or test build.
  static const bool simulateRelease = bool.fromEnvironment('SPLIZZ_SIMULATE_RELEASE');

  /// Use this instead of kDebugMode across your app.
  static bool get isDebug => kDebugMode && !simulateRelease;
}

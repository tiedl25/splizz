import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:splizz/data/app_config.dart';
import 'package:splizz/data/database.dart';
import 'package:splizz/main.dart' as app;
import 'package:splizz/ui/views/authview.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const updateChannel = MethodChannel('de.ffuf.in_app_update/methods');

  if (kIsWeb) {
    test('browser uses a web database name and omits the native auth redirect', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      expect(await DatabaseHelper.instance.getDatabasePath(), 'powersync.db');
      expect(AuthView(prefs: prefs).emailAuth.redirectTo, isNull);
    });
  }

  testWidgets('fresh startup defaults to online mode and shows sign-in', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    messenger.setMockMessageHandler('flutter/assets', (message) async {
      final name = const StringCodec().decodeMessage(message);
      if (name != 'keys.env') return null;
      return ByteData.sublistView(
        Uint8List.fromList(
          utf8.encode(
            'DEBUG_SUPABASE_URL=https://splizz.invalid\n'
            'DEBUG_SUPABASE_ANON_KEY=fake-test-key\n'
            'SUPABASE_URL=https://release.splizz.invalid\n'
            'SUPABASE_ANON_KEY=fake-release-test-key\n',
          ),
        ),
      );
    });
    const appLinks = MethodChannel('com.llfbandit.app_links/messages');
    messenger.setMockMethodCallHandler(appLinks, (_) async => null);
    final updateCalls = <String>[];
    messenger.setMockMethodCallHandler(updateChannel, (call) async {
      updateCalls.add(call.method);
      return {
        'updateAvailability': 1,
        'immediateAllowed': false,
        'flexibleAllowed': false,
        'installStatus': 0,
        'packageName': 'test.splizz',
        'updatePriority': 0,
      };
    });
    addTearDown(() {
      messenger.setMockMessageHandler('flutter/assets', null);
      messenger.setMockMethodCallHandler(appLinks, null);
      messenger.setMockMethodCallHandler(updateChannel, null);
      rootBundle.evict('keys.env');
    });
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getBool('offline'), isNull);
    await tester.runAsync(app.main);
    addTearDown(Supabase.instance.dispose);
    await tester.pumpAndSettle();
    expect(preferences.getBool('offline'), isFalse);
    expect(find.byType(AuthView), findsOneWidget);
    expect(updateCalls, AppConfig.isDebug ? isEmpty : ['checkForUpdate']);
  });

  for (final (label, immediate, flexible, failure, expected) in [
    (
      'immediate',
      true,
      true,
      null,
      ['checkForUpdate', 'performImmediateUpdate'],
    ),
    (
      'flexible',
      false,
      true,
      null,
      ['checkForUpdate', 'startFlexibleUpdate', 'completeFlexibleUpdate'],
    ),
    ('unavailable', false, false, null, ['checkForUpdate']),
    (
      'cancelled flexible',
      false,
      true,
      'USER_DENIED_UPDATE',
      ['checkForUpdate', 'startFlexibleUpdate'],
    ),
    (
      'Play Store failure',
      true,
      false,
      'LOW_STORAGE',
      ['checkForUpdate', 'performImmediateUpdate'],
    ),
  ]) {
    test('startup update handles $label', () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(updateChannel, (call) async {
        calls.add(call.method);
        if (call.method == 'checkForUpdate') {
          return {
            'updateAvailability': immediate || flexible ? 2 : 1,
            'immediateAllowed': immediate,
            'flexibleAllowed': flexible,
            'installStatus': 0,
            'packageName': 'test.splizz',
            'updatePriority': 0,
          };
        }
        if (failure != null) {
          throw PlatformException(
            code: failure,
            message: 'Simulated update failure',
          );
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(updateChannel, null),
      );

      await app.checkAppUpdate();
      expect(calls, expected);
    });
  }
  test('startup continues when Play returns an unexpected result', () async {
    final messages = <String?>[];
    final previousDebugPrint = debugPrint;
    debugPrint = (message, {wrapWidth}) => messages.add(message);
    messenger.setMockMethodCallHandler(updateChannel, (_) async => {});
    addTearDown(() {
      debugPrint = previousDebugPrint;
      messenger.setMockMethodCallHandler(updateChannel, null);
    });
    await app.checkAppUpdate();
    expect(messages.single, startsWith('Unknown update error:'));
  });
}

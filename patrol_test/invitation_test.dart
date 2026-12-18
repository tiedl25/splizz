import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:patrol/patrol.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:splizz/data/app_config.dart';
import 'package:splizz/data/database.dart';
import 'package:splizz/main.dart';
import 'package:splizz/resources/strings.dart';
import 'package:splizz/ui/dialogs/transactiondialog.dart';
import 'package:splizz/ui/views/authview.dart';
import 'package:splizz/ui/views/masterview.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _IsolatedPaths extends PathProviderPlatform {
  _IsolatedPaths(this.directory);

  final Directory directory;

  @override
  Future<String?> getApplicationSupportPath() async => directory.path;

  @override
  Future<String?> getApplicationDocumentsPath() async => directory.path;
}

void main() {
  const port = int.fromEnvironment('SPLIZZ_ANDROID_STAGING_PORT');
  const bridgeKey = String.fromEnvironment('SPLIZZ_ANDROID_STAGING_KEY');
  const syncTimeout = Duration(seconds: 45);

  patrolTest('joins a reusable invitation and syncs a limited member expense', (
    $,
  ) async {
    if (port == 0 || bridgeKey.isEmpty || !AppConfig.isDebug) {
      throw StateError(
        'Run the opt-in Android staging script with the debug app.',
      );
    }

    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    final client = http.Client();
    addTearDown(client.close);
    Future<dynamic> bridge(String path, {bool post = false}) async {
      final uri = Uri.http('127.0.0.1:$port', path);
      final headers = {'Authorization': 'Bearer $bridgeKey'};
      final response =
          await (post
                  ? client.post(uri, headers: headers)
                  : client.get(uri, headers: headers))
              .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        throw StateError(
          'Android staging bridge $path returned ${response.statusCode}',
        );
      }
      return jsonDecode(response.body);
    }

    final fixture = await bridge('/fixture') as Map<String, dynamic>;
    final group = fixture['group'] as String;
    final expense = fixture['expense'] as String;
    final directory = await Directory.systemTemp.createTemp('splizz-patrol-');
    final originalPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _IsolatedPaths(directory);
    addTearDown(() async {
      PathProviderPlatform.instance = originalPaths;
      await directory.delete(recursive: true);
    });
    await dotenv.load(fileName: 'keys.env');
    final supabase = await Supabase.initialize(
      url: dotenv.get('DEBUG_SUPABASE_URL'),
      publishableKey: dotenv.get('DEBUG_SUPABASE_ANON_KEY'),
      debug: false,
      authOptions: const FlutterAuthClientOptions(
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
    );
    addTearDown(supabase.dispose);
    final prefs = await SharedPreferences.getInstance();
    final previousOffline = prefs.getBool('offline');
    addTearDown(() async {
      if (previousOffline == null) {
        await prefs.remove('offline');
      } else {
        await prefs.setBool('offline', previousOffline);
      }
    });
    await prefs.setBool('offline', false);
    final store = DatabaseHelper.instance;
    await store.database;
    addTearDown(() async {
      await store.attachmentQueue.stopSyncing();
      final db = await store.database;
      await db.close();
    });

    Future<void> signIn(String email, String password) async {
      await $.pumpWidget(MyApp(sharedPreferences: prefs));
      await $(AuthView).waitUntilVisible();
      final fields = $(AuthView).$(TextFormField);
      // Use Flutter's text input API so disposable credentials stay out of Patrol's action logs.
      await $.tester.enterText(fields.at(0), email);
      await $.tester.enterText(fields.at(1), password);
      await $(AuthView)
          .$(ElevatedButton)
          .tap(settlePolicy: SettlePolicy.noSettle);
      await $(MasterView).waitUntilVisible(timeout: syncTimeout);
    }

    await signIn(fixture['email'] as String, fixture['password'] as String);
    await $(RefreshIndicator).waitUntilVisible(timeout: syncTimeout);
    expect($(group), findsNothing);
    expect(await bridge('/open', post: true), isTrue);
    await $(invitedToSplizz2).waitUntilVisible(timeout: syncTimeout);
    await $(dialogOk).tap();
    await $(group).waitUntilVisible(timeout: syncTimeout);
    await $(group).tap();
    await $(fixture['payer'] as String).waitUntilVisible(timeout: syncTimeout);
    expect($(Icons.share), findsNothing);

    await $(FloatingActionButton).tap();
    await $(Icons.add).hitTestable().tap();
    final dialog = $(TransactionDialog);
    await dialog.waitUntilVisible();
    await dialog.$(TextField).at(0).enterText(expense);
    await dialog.$(TextField).at(1).enterText('2400');
    await dialog.$(PayerBar).$(fixture['payer'] as String).tap();
    await dialog.$(dialogAdd).tap(settlePolicy: SettlePolicy.noSettle);
    await $(expense).waitUntilVisible(timeout: syncTimeout);

    final elapsed = Stopwatch()..start();
    Map<String, dynamic>? uploaded;
    do {
      uploaded = await bridge('/expense') as Map<String, dynamic>?;
      if (uploaded != null && (uploaded['splits'] as List).length == 3) break;
      await Future<void>.delayed(const Duration(milliseconds: 350));
    } while (elapsed.elapsed < syncTimeout);
    expect(uploaded?['value'], 24);
    expect(uploaded?['splits'], unorderedEquals([24, -12, -12]));

    await $.pumpWidget(const SizedBox.shrink());
    await store.logout();
    // The owner check uses a fresh authenticated cache on the same emulator.
    // The member already exercised the password form and invitation UI above.
    await supabase.client.auth.signInWithPassword(
      email: fixture['ownerEmail'] as String,
      password: fixture['ownerPassword'] as String,
    );
    await store.login().timeout(syncTimeout);
    await $.pumpWidget(MyApp(sharedPreferences: prefs));
    // App Links can retain the original deep link after switching accounts.
    // Wait for the loaded screen without requiring a hit test through its dialog.
    await $(RefreshIndicator).waitUntilExists(timeout: syncTimeout);
    await $.pumpAndSettle();
    if ($(invitedToSplizz2).exists) await $(dialogCancel).tap();
    await $(group).waitUntilVisible(timeout: syncTimeout);
    await $(group).tap();
    await $(expense).waitUntilVisible(timeout: syncTimeout);
    expect($(expense).hitTestable(), findsOneWidget);
    await $.pumpWidget(const SizedBox.shrink());
    await store.logout();
  });
}

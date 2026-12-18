import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:powersync/powersync.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:patrol/patrol.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:splizz/data/app_config.dart';
import 'package:splizz/data/database.dart';
import 'package:splizz/main.dart';
import 'package:splizz/models/schema.dart';
import 'package:splizz/resources/strings.dart';
import 'package:splizz/ui/dialogs/transactiondialog.dart';
import 'package:splizz/ui/views/authview.dart';
import 'package:splizz/ui/views/masterview.dart';
import 'package:splizz/ui/widgets/transactionList.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _IsolatedPaths extends PathProviderPlatform {
  _IsolatedPaths(this.directory);

  final Directory directory;

  @override
  Future<String?> getApplicationSupportPath() async => directory.path;

  @override
  Future<String?> getApplicationDocumentsPath() async => directory.path;
}

class _EditAuthClient extends http.BaseClient {
  final _client = http.Client();
  final successfulEditAuthorization = <String?>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _client.send(request);
    if (request.url.path == '/rest/v1/rpc/save_expense_edit' &&
        response.statusCode >= 200 &&
        response.statusCode < 300) {
      successfulEditAuthorization.add(request.headers['authorization']);
    }
    return response;
  }

  @override
  void close() => _client.close();
}

void main() {
  const port = int.fromEnvironment('SPLIZZ_ANDROID_STAGING_PORT');
  const bridgeKey = String.fromEnvironment('SPLIZZ_ANDROID_STAGING_KEY');
  const httpsInvitation = bool.fromEnvironment(
    'SPLIZZ_ANDROID_HTTPS_INVITATION',
  );
  const offlineRestart = bool.fromEnvironment('SPLIZZ_ANDROID_OFFLINE_RESTART');
  const networkRestart = bool.fromEnvironment('SPLIZZ_ANDROID_NETWORK_RESTART');
  const expiredSession = bool.fromEnvironment('SPLIZZ_ANDROID_EXPIRED_SESSION');
  const revokeMember = bool.fromEnvironment('SPLIZZ_ANDROID_REVOKE_MEMBER');
  const syncTimeout = Duration(seconds: 45);

  const testName = expiredSession
      ? 'refreshes an expired session before syncing a queued expense edit'
      : networkRestart
      ? 'syncs a pending expense edit after Android loses its network and restarts'
      : offlineRestart
      ? 'preserves an offline expense across an Android process restart'
      : httpsInvitation
      ? 'keeps an HTTPS invitation through sign-in and syncs the member expense'
      : revokeMember
      ? 'discards a queued expense edit after group access is revoked'
      : 'joins a reusable invitation and syncs a limited member expense';

  patrolTest(testName, ($) async {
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
    final editedExpense = '$expense edited offline';
    const processRestart = offlineRestart || networkRestart;
    final resumeOffline = processRestart && fixture['offlineSaved'] == true;
    final directory = processRestart
        ? Directory(
            '${(await getApplicationSupportDirectory()).path}'
            '/staging-${fixture['id']}',
          )
        : await Directory.systemTemp.createTemp('splizz-patrol-');
    if (!resumeOffline) await directory.create(recursive: true);
    var preserveDatabase = false;
    final originalPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _IsolatedPaths(directory);
    addTearDown(() async {
      PathProviderPlatform.instance = originalPaths;
      if (!preserveDatabase && await directory.exists()) {
        await directory.delete(recursive: true);
      }
    });
    final sessionKey = 'splizz-staging-${fixture['id']}';
    await dotenv.load(fileName: 'keys.env');
    final editAuthClient = expiredSession && resumeOffline
        ? _EditAuthClient()
        : null;
    if (editAuthClient != null) addTearDown(editAuthClient.close);
    final supabase = await Supabase.initialize(
      url: dotenv.get('DEBUG_SUPABASE_URL'),
      publishableKey: dotenv.get('DEBUG_SUPABASE_ANON_KEY'),
      httpClient: editAuthClient,
      debug: false,
      authOptions: FlutterAuthClientOptions(
        detectSessionInUri: false,
        localStorage: networkRestart
            ? SharedPreferencesLocalStorage(persistSessionKey: sessionKey)
            : const EmptyLocalStorage(),
      ),
    );
    addTearDown(supabase.dispose);
    final prefs = await SharedPreferences.getInstance();
    final previousOffline = prefs.getBool('offline');
    addTearDown(() async {
      if (networkRestart && !preserveDatabase) await prefs.remove(sessionKey);
      if (previousOffline == null) {
        await prefs.remove('offline');
      } else {
        await prefs.setBool('offline', previousOffline);
      }
    });
    await prefs.setBool('offline', false);
    final store = DatabaseHelper.instance;
    if (resumeOffline && !networkRestart) {
      expect(await bridge('/expense'), isNull);
      final path = await store.getDatabasePath();
      expect(File(path).existsSync(), isTrue);
      final saved = PowerSyncDatabase(schema: schema, path: path);
      try {
        await saved.initialize();
        final transaction = await saved.get(
          'SELECT id, value FROM transactions WHERE item_id = ? AND description = ?',
          [fixture['id'], expense],
        );
        expect(transaction['value'], 24);
        final splits = await saved.getAll(
          'SELECT value FROM operations WHERE transaction_id = ?',
          [transaction['id']],
        );
        expect(
          splits.map((row) => row['value']),
          unorderedEquals([24, -12, -12]),
        );
        expect(await saved.getNextCrudTransaction(), isNotNull);
        expect(await bridge('/expense'), isNull);
      } finally {
        await saved.close();
      }
      // Restore the account before opening the normal store. Its startup
      // connects the persisted queue without running the sign-in migration.
      await supabase.client.auth.signInWithPassword(
        email: fixture['email'] as String,
        password: fixture['password'] as String,
      );
    }
    final db = await store.database;
    addTearDown(() async {
      await store.attachmentQueue.stopSyncing();
      final db = await store.database;
      await db.close();
    });

    Future<void> signIn(String email, String password) async {
      final fields = $(AuthView).$(TextFormField);
      // Use Flutter's text input API so disposable credentials stay out of Patrol's action logs.
      await $.tester.enterText(fields.at(0), email);
      await $.tester.enterText(fields.at(1), password);
      await $(AuthView)
          .$(ElevatedButton)
          .tap(settlePolicy: SettlePolicy.noSettle);
      await $(MasterView).waitUntilExists(timeout: syncTimeout);
    }

    Future<void> openGroup() async {
      await $.pumpWidget(MyApp(sharedPreferences: prefs));
      // App Links may retain the invitation after changing accounts.
      await $(RefreshIndicator).waitUntilExists(timeout: syncTimeout);
      await $.pumpAndSettle();
      if ($(invitedToSplizz2).exists) await $(dialogCancel).tap();
      await $(group).waitUntilVisible(timeout: syncTimeout);
      await $(group).tap();
    }

    if (!resumeOffline) {
      expect(supabase.client.auth.currentSession, isNull);
      if (httpsInvitation) {
        // Deliver the native intent before mounting the app's first Flutter screen.
        expect(await bridge('/open-https', post: true), isTrue);
      }
      await $.pumpWidget(MyApp(sharedPreferences: prefs));
      await $(AuthView).waitUntilVisible();
      await signIn(fixture['email'] as String, fixture['password'] as String);
      if (!httpsInvitation) {
        await $(RefreshIndicator).waitUntilVisible(timeout: syncTimeout);
        expect(await bridge('/open', post: true), isTrue);
      }
      await $(invitedToSplizz2).waitUntilVisible(timeout: syncTimeout);
      expect($(group), findsNothing);
      await $(dialogOk).tap();
      await $(group).waitUntilVisible(timeout: syncTimeout);
      await $(group).tap();
      await $(fixture['payer'] as String)
          .waitUntilVisible(timeout: syncTimeout);
      expect($(Icons.share), findsNothing);

      if (offlineRestart) {
        await db.disconnect();
        expect(await bridge('/expense'), isNull);
      }

      await $(FloatingActionButton).tap();
      await $(Icons.add).hitTestable().tap();
      final dialog = $(TransactionDialog);
      await dialog.$(TextField).first.waitUntilVisible();
      await dialog.$(TextField).at(0).enterText(expense);
      await dialog.$(TextField).at(1).enterText('2400');
      await dialog.$(PayerBar).$(fixture['payer'] as String).tap();
      await dialog.$(dialogAdd).tap(settlePolicy: SettlePolicy.noSettle);
      await $(expense).waitUntilVisible(timeout: syncTimeout);
      if (offlineRestart) {
        expect(await bridge('/expense'), isNull);
        expect(await db.getNextCrudTransaction(), isNotNull);
        await $.pumpWidget(const SizedBox.shrink());
        expect(await bridge('/offline-saved', post: true), isTrue);
        preserveDatabase = true;
        return;
      }
    }

    String? restoredExpenseId;
    Session? expiredMemberSession;
    if (resumeOffline && networkRestart) {
      expect(supabase.client.auth.currentUser?.email, fixture['email']);
      final saved = await db.get(
        'SELECT id, value FROM transactions WHERE item_id = ? AND description = ?',
        [fixture['id'], editedExpense],
      );
      restoredExpenseId = saved['id'] as String;
      expect(saved['value'], 36);
      expect(
        (await db.getAll(
          'SELECT value FROM operations WHERE transaction_id = ?',
          [restoredExpenseId],
        )).map((row) => row['value']),
        unorderedEquals([36, -18, -18]),
      );
      await openGroup();
      await $(TransactionTile)
          .$(editedExpense)
          .waitUntilVisible(timeout: syncTimeout);
      expect((await db.getUploadQueueStats()).count, greaterThan(0));
      final original = await bridge('/expense') as Map<String, dynamic>;
      expect(original['id'], restoredExpenseId);
      expect(original['description'], expense);
      expect(original['value'], 24);
      expect(original['splits'], unorderedEquals([24, -12, -12]));
      if (expiredSession) {
        // Simulate elapsed time for this client while keeping its real dev
        // refresh token. Supabase still handles the refresh over the network.
        expiredMemberSession = supabase.client.auth.currentSession!;
        expect(expiredMemberSession.isExpired, isFalse);
        expiredMemberSession.expiresAt = 0;
        expect(expiredMemberSession.isExpired, isTrue);
      }
      expect(await bridge('/network-on', post: true), isTrue);
    }

    final expectedExpense = resumeOffline && networkRestart
        ? editedExpense
        : expense;
    final expectedValue = resumeOffline && networkRestart ? 36 : 24;
    final elapsed = Stopwatch()..start();
    Map<String, dynamic>? uploaded;
    do {
      uploaded = await bridge('/expense') as Map<String, dynamic>?;
      if (uploaded != null &&
          uploaded['description'] == expectedExpense &&
          (uploaded['splits'] as List).length == 3 &&
          (await db.getUploadQueueStats()).count == 0) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 350));
    } while (elapsed.elapsed < syncTimeout);
    expect(uploaded?['count'], 1);
    expect(uploaded?['description'], expectedExpense);
    expect(uploaded?['value'], expectedValue);
    expect(
      uploaded?['splits'],
      unorderedEquals([expectedValue, -expectedValue / 2, -expectedValue / 2]),
    );
    if (restoredExpenseId != null) expect(uploaded?['id'], restoredExpenseId);
    expect((await db.getUploadQueueStats()).count, 0);
    if (expiredMemberSession != null) {
      final refreshed = supabase.client.auth.currentSession!;
      expect(refreshed.user.id, expiredMemberSession.user.id);
      expect(refreshed.isExpired, isFalse);
      expect(
        refreshed.accessToken == expiredMemberSession.accessToken,
        isFalse,
      );
      final editAuthorization = editAuthClient!.successfulEditAuthorization;
      expect(editAuthorization.length, 1);
      expect(
        editAuthorization.single == 'Bearer ${refreshed.accessToken}',
        isTrue,
      );
    }

    if (revokeMember || (networkRestart && !resumeOffline)) {
      if (networkRestart) {
        expect(await bridge('/network-off', post: true), isTrue);
      } else {
        await db.disconnect();
      }
      await $(expense).tap();
      await $(Icons.edit).hitTestable().tap();
      final dialog = $(TransactionDialog);
      await dialog.$(TextField).first.waitUntilVisible();
      await dialog.$(TextField).first.enterText(editedExpense);
      if (networkRestart) await dialog.$(TextField).at(1).enterText('3600');
      await dialog.$(dialogOk).tap(settlePolicy: SettlePolicy.noSettle);
      await $(TransactionTile)
          .$(editedExpense)
          .waitUntilVisible(timeout: syncTimeout);
      final remoteBeforeReconnect =
          await bridge('/expense') as Map<String, dynamic>;
      expect(remoteBeforeReconnect['description'], expense);
      expect(await db.getNextCrudTransaction(), isNotNull);

      if (networkRestart) {
        await $.pumpWidget(const SizedBox.shrink());
        expect(await bridge('/offline-saved', post: true), isTrue);
        preserveDatabase = true;
        return;
      }

      expect(await bridge('/revoke-member', post: true), isTrue);
      await $.tester.pageBack();
      await $(group).waitUntilVisible(timeout: syncTimeout);
      await store.connectToDatabase(db);
      final deadline = Stopwatch()..start();
      while (deadline.elapsed < syncTimeout) {
        await $.pump(const Duration(milliseconds: 100));
        if (!$(group).exists && (await db.getUploadQueueStats()).count == 0) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      expect($(MasterView).hitTestable(), findsOneWidget);
      expect($(group), findsNothing);
      expect((await db.getUploadQueueStats()).count, 0);
      final retained = await bridge('/expense') as Map<String, dynamic>;
      expect(retained['count'], 1);
      expect(retained['description'], expense);
      expect(retained['value'], 24);
      expect(retained['splits'], unorderedEquals([24, -12, -12]));
    }

    await $.pumpWidget(const SizedBox.shrink());
    await store.logout();
    // The owner check uses a fresh authenticated cache on the same emulator.
    // The member already exercised the password form and invitation UI above.
    await supabase.client.auth.signInWithPassword(
      email: fixture['ownerEmail'] as String,
      password: fixture['ownerPassword'] as String,
    );
    await store.login().timeout(syncTimeout);
    await openGroup();
    await $(expectedExpense).waitUntilVisible(timeout: syncTimeout);
    expect($(expectedExpense).hitTestable(), findsOneWidget);
    if (revokeMember) expect($(editedExpense), findsNothing);
    await $.pumpWidget(const SizedBox.shrink());
    await store.logout();
  });
}

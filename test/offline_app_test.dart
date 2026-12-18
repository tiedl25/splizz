import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart' show CupertinoButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_colorpicker/flutter_colorpicker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:image_picker/image_picker.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:powersync/powersync.dart';
import 'package:powersync/attachments/attachments.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:splizz/bloc/detailview_bloc.dart';
import 'package:splizz/bloc/detailview_states.dart';
import 'package:splizz/bloc/masterview_bloc.dart';
import 'package:splizz/bloc/masterview_states.dart';
import 'package:splizz/bloc/transactionDialog_bloc.dart';
import 'package:splizz/bloc/transactionDialog_states.dart';
import 'package:splizz/data/app_config.dart';
import 'package:splizz/data/database.dart';
import 'package:splizz/main.dart';
import 'package:splizz/models/item.model.dart';
import 'package:splizz/models/member.model.dart';
import 'package:splizz/models/schema.dart';
import 'package:splizz/models/transaction.model.dart';
import 'package:splizz/resources/strings.dart';
import 'package:splizz/resources/colormap.dart';
import 'package:splizz/ui/dialogs/addMemberDialog.dart';
import 'package:splizz/ui/dialogs/itemdialog.dart';
import 'package:splizz/ui/dialogs/memberDialog.dart';
import 'package:splizz/ui/dialogs/sharedialog.dart';
import 'package:splizz/ui/dialogs/transactiondialog.dart';
import 'package:splizz/ui/theme/light_theme.dart';
import 'package:splizz/ui/views/authview.dart';
import 'package:splizz/ui/views/detailview.dart';
import 'package:splizz/ui/views/masterview.dart';
import 'package:splizz/ui/widgets/detailviewMemberBar.dart';
import 'package:splizz/ui/widgets/dismissTile.dart';
import 'package:splizz/ui/widgets/customDialog.dart';
import 'package:splizz/ui/widgets/transactionList.dart';
import 'package:splizz/models/operation.model.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/auth_session.dart';

class _TemporaryPaths extends PathProviderPlatform {
  _TemporaryPaths(this.directory);

  final Directory directory;
  bool failNextDocumentsLookup = false;

  @override
  Future<String?> getApplicationSupportPath() async => directory.path;

  @override
  Future<String?> getApplicationDocumentsPath() async {
    if (failNextDocumentsLookup) {
      failNextDocumentsLookup = false;
      throw StateError('Simulated image cleanup failure');
    }
    return directory.path;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final store = DatabaseHelper.instance;
  late PowerSyncDatabase db;
  late SharedPreferences prefs;
  late Directory testDirectory;
  var signInRequests = 0;
  var allowTestSignIn = false;
  var rejectReusableInvite = false;
  final signUpRequests = <Map<String, dynamic>>[];

  setUpAll(() async {
    final directory = await Directory.systemTemp.createTemp('splizz-offline-');
    testDirectory = directory;
    final originalPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TemporaryPaths(directory);
    addTearDown(() async {
      PathProviderPlatform.instance = originalPaths;
      await directory.delete(recursive: true);
    });
    PackageInfo.setMockInitialValues(
      appName: 'Splizz',
      packageName: 'test.splizz',
      version: '3.0.2',
      buildNumber: '51',
      buildSignature: '',
    );
    SharedPreferences.setMockInitialValues({'offline': true});
    prefs = await SharedPreferences.getInstance();
    final supabase = await Supabase.initialize(
      url: 'https://splizz.invalid',
      publishableKey: 'offline-test-key',
      httpClient: MockClient((request) async {
        if (request.url.path ==
            '/rest/v1/rpc/create_reusable_item_invitation') {
          if (rejectReusableInvite) {
            return http.Response(
              '{"code":"42501","message":"Sharing denied"}',
              403,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            jsonEncode('reusable-link-token'),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/rpc/claim_reusable_item_invitation') {
          final payload = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode(
              payload['invitation_id'] == 'delayed-link'
                  ? 'joined'
                  : 'unavailable',
            ),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/auth/v1/token') {
          signInRequests++;
          if (allowTestSignIn) {
            return http.Response(
              jsonEncode(testSessionData()),
              200,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            '{"code":"invalid_credentials","msg":"Invalid login credentials"}',
            400,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/auth/v1/signup') {
          final payload = jsonDecode(request.body) as Map<String, dynamic>;
          signUpRequests.add(payload);
          return http.Response(
            jsonEncode({
              'id': 'new-account',
              'email': payload['email'],
              'aud': 'authenticated',
              'created_at': '2025-06-01T00:00:00Z',
              'app_metadata': <String, Object>{},
              'user_metadata': <String, Object>{},
            }),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('', 204, request: request);
      }),
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
    );
    addTearDown(supabase.dispose);
    db = await store.database;
    addTearDown(() => db.close());
  });

  setUp(() async {
    signInRequests = 0;
    allowTestSignIn = false;
    rejectReusableInvite = false;
    signUpRequests.clear();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in ['messages', 'events']) {
      final channel = MethodChannel('com.llfbandit.app_links/$name');
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }
    for (final table in ['operations', 'transactions', 'members', 'items']) {
      await db.execute('DELETE FROM $table');
    }
    await prefs.setBool('offline', true);
  });

  Future<(MasterViewCubit, DetailViewCubit)> openTrip() async {
    final item = Item(id: 'trip', name: 'Trip');
    await db.execute(
      'INSERT INTO items (name, image, timestamp, id) VALUES (?, ?, ?, ?)',
      item.toMap().values.toList(),
    );
    await store.insertMember(
      Member(
        id: 'alex',
        itemId: item.id,
        name: 'Alex',
        email: 'thisIsMe',
        color: Colors.amber.toARGB32(),
      ),
    );
    await store.insertMember(
      Member(
        id: 'sam',
        itemId: item.id,
        name: 'Sam',
        color: Colors.blue.toARGB32(),
      ),
    );
    final master = MasterViewCubit(prefs);
    addTearDown(master.close);
    await master.stream.firstWhere((state) => state is MasterViewLoaded);
    final detail = DetailViewCubit(item, masterViewCubit: master);
    addTearDown(detail.close);
    await detail.stream.firstWhere((state) => state is DetailViewLoaded);
    return (master, detail);
  }

  Future<void> waitForWidget(WidgetTester tester, Finder finder) async {
    for (var attempt = 0; attempt < 100; attempt++) {
      await tester.pump(const Duration(milliseconds: 25));
      if (finder.evaluate().isNotEmpty) {
        await tester.pumpAndSettle();
        return;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    expect(finder, findsWidgets);
  }

  Future<void> showDetail(WidgetTester tester, DetailViewCubit detail) async {
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider.value(value: detail, child: const DetailView()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<DetailViewCubit> prepareDetail(WidgetTester tester) async {
    final detail = await tester.runAsync(() async {
      final (_, detail) = await openTrip();
      return detail;
    });
    return detail!;
  }

  test(
    'failed sign-in sync preserves a group, expense and attachment for retry',
    () async {
      final (_, detail) = await openTrip();
      final item = detail.state.item;
      final photo = Uint8List.fromList([1, 21, 64, 15]);
      await store.uploadItemImage(photo, item.id);
      final expense = Transaction(
        id: 'meal',
        itemId: item.id,
        description: 'Dinner',
        memberId: 'alex',
        date: DateTime.utc(2025, 6, 12),
        value: 10,
        operations: [
          Operation(
            itemId: item.id,
            memberId: 'alex',
            transactionId: 'meal',
            value: 10,
          ),
          Operation(
            itemId: item.id,
            memberId: 'sam',
            transactionId: 'meal',
            value: -10,
          ),
        ],
      );
      await store.insertTransaction(expense);
      await restoreTestSession();

      await expectLater(
        store.login(
          synchronize: (_) async => throw StateError('First sync failed'),
        ),
        throwsStateError,
      );

      final retained = await store.getItem(item.id);
      expect(retained.image, photo);
      expect(retained.history.single.operations.map((entry) => entry.value), [
        10,
        -10,
      ]);
      expect(retained.members.first.email, 'thisIsMe');

      await store.login(synchronize: (_) async {});
      final stored = await store.getItem(item.id);
      expect(stored.image, photo);
      expect(stored.history.single.id, expense.id);
      expect(stored.members.first.email, 'alex@example.com');
      expect(stored.members.map((member) => member.balance), [10, -10]);
      expect((await store.getPermission(item.id, 'alex')).fullAccess, isTrue);
      expect(await db.getAll('SELECT * FROM inactive_local_items'), isEmpty);

      await store.logout();
      db = await store.database;
      expect(Supabase.instance.client.auth.currentSession, isNull);
      expect(store.logoutInProgress, isFalse);
      expect(await store.getItems(), isEmpty);
      expect(await store.getItemImagePath(db, item.id), isNull);
    },
  );

  Future<void> startLocalSignedInSession() async {
    await restoreTestSession();
    await store.login(synchronize: (_) async {});
    addTearDown(() async {
      await Supabase.instance.client.auth.signOut(scope: SignOutScope.local);
      await db.disconnectAndClear();
      await db.updateSchema(localSchema);
    });
  }

  test('an attachment timeout during sign-in leaves the offline ledger available for retry', () async {
    await openTrip();
    await restoreTestSession();
    await expectLater(
      store.login(
        synchronize: (syncDb) async {
          await syncDb.execute(
            "INSERT INTO items (name, image, timestamp, id) VALUES (?, ?, ?, ?)",
            Item(
              id: 'sync-item',
              name: 'Pending photo',
              imagePath: 'not-downloaded.jpg',
            ).toMap().values.toList(),
          );
          expect(await store.getItemImagePath(syncDb, 'sync-item'), isNull);
          await store.waitForAttachmentSync(syncDb, timeout: Duration.zero);
        },
      ),
      throwsA(isA<TimeoutException>()),
    );
    expect((await store.getItem('trip')).members, hasLength(2));
    await store.login(synchronize: (_) async {});
    expect((await store.getItem('trip')).members, hasLength(2));
    await store.logout();
    db = await store.database;
  });

  test(
    'logout still signs out and resets local data if image cleanup fails',
    () async {
      await openTrip();
      await startLocalSignedInSession();
      final paths = PathProviderPlatform.instance as _TemporaryPaths;
      paths.failNextDocumentsLookup = true;
      final warnings = store.logger.onRecord.firstWhere(
        (record) =>
            record.message == 'Failed to delete local images during logout.',
      );
      await store.logout();
      db = await store.database;
      expect((await warnings).error, isA<StateError>());
      expect(Supabase.instance.client.auth.currentSession, isNull);
      expect(store.logoutInProgress, isFalse);
      expect(await store.getItems(), isEmpty);
    },
  );

  test('logout recovers an offline database when the previous connection is already closed', () async {
    await openTrip();
    await startLocalSignedInSession();
    await db.close();
    final warning = store.logger.onRecord.firstWhere(
      (record) =>
          record.message ==
          'Failed to disconnect and clear PowerSync during logout.',
    );
    await store.logout();
    db = await store.database;
    expect(
      (await warning.timeout(const Duration(seconds: 2))).error,
      isNotNull,
    );
    expect(Supabase.instance.client.auth.currentSession, isNull);
    expect(store.logoutInProgress, isFalse);
    expect(await store.getItems(), isEmpty);
  });

  test(
    'sign-in migration cannot touch offline data without an account',
    () async {
      await openTrip();
      await expectLater(store.login(), throwsStateError);
      expect((await store.getItem('trip')).members, hasLength(2));
      expect(await db.getNextCrudTransaction(), isNull);
    },
  );

  test(
    'attachment polling waits for a missing file and stops after its deadline',
    () async {
      final (_, detail) = await openTrip();
      final itemId = detail.state.item.id;
      await db.execute('UPDATE items SET image = ? WHERE id = ?', [
        'incoming.jpg',
        itemId,
      ]);
      await expectLater(
        store.waitForAttachmentSync(
          db,
          pollInterval: Duration.zero,
          timeout: const Duration(milliseconds: 15),
        ),
        throwsA(isA<TimeoutException>()),
      );
      final directory = await Directory('${testDirectory.path}/attachments')
          .create(recursive: true);
      await File('${directory.path}/incoming.jpg').writeAsBytes([1, 2, 3]);
      await store.waitForAttachmentSync(
        db,
        timeout: const Duration(seconds: 1),
      );
    },
  );

  testWidgets(
    'the share dialog sends addressed and reusable links and shows a denied request',
    (tester) async {
      const shareChannel = MethodChannel('dev.fluttercommunity.plus/share');
      final sharedLinks = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(shareChannel, (call) async {
        expect(call.method, 'share');
        sharedLinks.add(call.arguments['text'] as String);
        return 'dev.fluttercommunity.plus/share/unavailable';
      });
      addTearDown(() => messenger.setMockMethodCallHandler(shareChannel, null));
      final detail = await prepareDetail(tester);
      await tester.runAsync(() async {
        await restoreTestSession();
        await store.login(synchronize: (_) async {});
        await detail.fetchData();
      });
      await showDetail(tester, detail);
      await tester.tap(find.byIcon(Icons.share));
      await tester.pumpAndSettle();
      expect(find.text(shareSplizzDialogTitle), findsOneWidget);

      expect(find.text(optionalInvitationEmail), findsOneWidget);
      expect(find.text(reusableInvitationHint), findsOneWidget);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect((detail.state as DetailViewShareDialog).fullAccess, isTrue);
      await tester.pump(const Duration(seconds: 3));

      final emailField = find.widgetWithText(
        TextField,
        optionalInvitationEmail,
      );
      final confirm = find.widgetWithText(CupertinoButton, dialogOk);
      Future<void> shareLink() async {
        final button = tester.widget<CupertinoButton>(confirm);
        await tester.runAsync(() async {
          button.onPressed!();
          await detail.stream
              .firstWhere(
                (event) =>
                    event is DetailViewShareDialogShowLink ||
                    event is DetailViewShareDialogShowSnackBar,
              )
              .timeout(const Duration(seconds: 5));
        });
        await tester.pumpAndSettle();
      }

      await tester.enterText(emailField, 'sam@example.com');
      await shareLink();
      final invitation = await tester.runAsync(
        () => db.get('SELECT * FROM shared WHERE user_email = ?', [
          'sam@example.com',
        ]),
      );
      expect(invitation!['full_access'], 1);
      expect(invitation['user_id'], isNull);
      expect(sharedLinks.single, endsWith('/splizz?id=${invitation['id']}'));
      await tester.enterText(emailField, '  ');
      rejectReusableInvite = true;
      await shareLink();
      expect(find.text(notAuthorized), findsOneWidget);
      expect(sharedLinks, hasLength(1));
      rejectReusableInvite = false;
      await shareLink();
      expect(sharedLinks.last, endsWith('/splizz?id=reusable-link-token'));
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await Supabase.instance.client.auth.signOut(scope: SignOutScope.local);
        await db.disconnectAndClear();
        await db.updateSchema(localSchema);
      });
    },
  );

  testWidgets('auth screen lets users continue offline', (tester) async {
    await prefs.setBool('offline', false);
    await tester.pumpWidget(
      MaterialApp(
        initialRoute: '/auth',
        routes: {
          '/': (_) => const Scaffold(body: Text('Offline home')),
          '/auth': (_) => AuthView(prefs: prefs),
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(continueWithoutAccount));
    await tester.tap(find.text(continueWithoutAccount));
    await tester.pumpAndSettle();
    expect(prefs.getBool('offline'), isTrue);
    expect(find.text('Offline home'), findsOneWidget);
  });

  test(
    'a signed-in group creator gets full access and a queued photo',
    () async {
      await startLocalSignedInSession();
      final bytes = await File('images/image_1.jpg').readAsBytes();
      final item = Item(
        id: 'signed-in-new-group',
        name: 'Shared weekend',
        image: bytes,
      );
      await store.insertItem(item);
      final grant = await store.getPermission(item.id, 'alex');
      expect(grant.fullAccess, isTrue);
      expect(grant.userEmail, 'alex@example.com');
      expect(await store.canEditItem(item.id), isTrue);
      expect((await store.getItem(item.id)).image, bytes);
      final pending = await db.getNextCrudTransaction();
      expect(pending?.crud.single.table, 'items');
    },
  );

  testWidgets(
    'a rejected sign-in stays on the auth screen and shows the error',
    (tester) async {
      await prefs.setBool('offline', false);
      await tester.pumpWidget(MyApp(sharedPreferences: prefs));
      expect(find.byType(AuthView), findsOneWidget);
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.first, 'alex@example.com');
      await tester.enterText(fields.at(1), 'incorrect-password');
      final submit = find.byType(ElevatedButton);
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await waitForWidget(tester, find.text('Invalid login credentials'));
      expect(signInRequests, 1);
      expect(find.byType(AuthView), findsOneWidget);
      expect(Supabase.instance.client.auth.currentSession, isNull);
      expect(prefs.getBool('offline'), isFalse);
      await tester.pump(const Duration(seconds: 6));
    },
  );

  testWidgets('sign-up asks the user to verify their email before continuing', (
    tester,
  ) async {
    await prefs.setBool('offline', false);
    await tester.pumpWidget(MyApp(sharedPreferences: prefs));
    final toggle = find.byKey(const ValueKey('toggleSignInButton'));
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.first, 'new@example.com');
    await tester.enterText(fields.at(1), 'test-password');
    final submit = find.byType(ElevatedButton);
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await waitForWidget(tester, find.text(checkEmail));
    expect(signUpRequests.single['email'], 'new@example.com');
    expect(signInRequests, 0);
    expect(find.byType(AuthView), findsOneWidget);
    expect(Supabase.instance.client.auth.currentSession, isNull);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets(
    'password sign-in shows loading until the offline ledger is imported',
    (tester) async {
      await prepareDetail(tester);
      allowTestSignIn = true;
      final startImport = Completer<void>();
      final imported = Completer<void>();
      addTearDown(() async {
        await Supabase.instance.client.auth.signOut(scope: SignOutScope.local);
        await db.disconnectAndClear();
        await db.updateSchema(localSchema);
      });
      await tester.pumpWidget(
        MaterialApp(
          initialRoute: '/auth',
          routes: {
            '/': (_) => const Scaffold(body: Text('Signed-in home')),
            '/auth': (_) => AuthView(
              prefs: prefs,
              importOfflineData: () async {
                await startImport.future;
                await store.login(synchronize: (_) async {});
                imported.complete();
              },
            ),
          },
        ),
      );
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.first, 'alex@example.com');
      await tester.enterText(fields.at(1), 'test-password');
      final submit = find.byType(ElevatedButton);
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Signed-in home').hitTestable(), findsNothing);
      startImport.complete();
      await waitForWidget(tester, find.text('Signed-in home').hitTestable());
      expect(imported.isCompleted, isTrue);
      expect(signInRequests, 1);
      expect(find.byType(AuthView, skipOffstage: false), findsNothing);
      final grant = await tester.runAsync(
        () => store.getPermission('trip', 'alex'),
      );
      expect(grant?.fullAccess, isTrue);
    },
  );

  testWidgets('settings sign-in leaves offline mode and opens auth', (
    tester,
  ) async {
    await tester.pumpWidget(MyApp(sharedPreferences: prefs));
    await waitForWidget(tester, find.text(noItemsInList));
    await tester.tap(find.byIcon(Icons.settings));
    final signInTile = find.widgetWithText(ListTile, login);
    await waitForWidget(tester, signInTile);
    await tester.ensureVisible(signInTile);
    await tester.tap(signInTile);
    await waitForWidget(tester, find.byType(AuthView));
    expect(prefs.getBool('offline'), isFalse);
    expect(find.byType(MasterView, skipOffstage: false), findsNothing);
  });

  testWidgets('settings can cancel logout and then sign out', (tester) async {
    await tester.runAsync(restoreTestSession);
    await prefs.setBool('offline', false);
    await tester.pumpWidget(MyApp(sharedPreferences: prefs));
    await waitForWidget(tester, find.text(noItemsInList));
    await tester.tap(find.byIcon(Icons.settings));
    final signOutTile = find.widgetWithText(ListTile, logout);
    await waitForWidget(tester, signOutTile);
    await tester.ensureVisible(signOutTile);
    await tester.tap(signOutTile);
    await tester.pumpAndSettle();
    expect(find.text(logoutDialogTitle), findsOneWidget);
    await tester.tap(find.text(dialogCancel));
    await tester.pumpAndSettle();
    expect(find.text(logoutDialogTitle), findsNothing);
    expect(Supabase.instance.client.auth.currentSession, isNotNull);
    await tester.tap(signOutTile);
    await tester.pumpAndSettle();
    final confirm = tester.widget<CustomDialog>(find.byType(CustomDialog));
    await tester.runAsync(() async {
      await confirm.onConfirmed!();
      db = await store.database;
    });
    await waitForWidget(tester, find.byType(AuthView));
    expect(Supabase.instance.client.auth.currentSession, isNull);
    expect(prefs.getBool('offline'), isFalse);
  });

  testWidgets(
    'settings switches apply dark mode and persist manual preferences',
    (tester) async {
      await prefs.setBool('systemTheme', true);
      await prefs.setBool('darkMode', false);
      await tester.pumpWidget(MyApp(sharedPreferences: prefs));
      await waitForWidget(tester, find.text(noItemsInList));
      await tester.tap(find.byIcon(Icons.settings));
      await waitForWidget(tester, find.text('3.0.2'));
      final manual = find.widgetWithText(SwitchListTile, darkModeText);
      expect(tester.widget<SwitchListTile>(manual).onChanged, isNull);
      await tester.tap(find.text(useSystemTheme));
      await tester.pumpAndSettle();
      await tester.tap(find.text(darkModeText));
      await tester.pumpAndSettle();
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.dark,
      );
      expect(prefs.getBool('systemTheme'), isFalse);
      expect(prefs.getBool('darkMode'), isTrue);
    },
  );
}

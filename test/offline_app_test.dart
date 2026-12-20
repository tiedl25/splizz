import 'dart:async';
import 'dart:convert';
import 'dart:io';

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
import 'package:splizz/data/backend_connector.dart';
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
import 'package:splizz/ui/dialogs/payoffdialog.dart' show Paymap;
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
  var rejectRefresh = false;
  var signInAsOtherAccount = false;
  final uploadedEdits = <Map<String, dynamic>>[];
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
        if (request.url.path == '/rest/v1/rpc/save_expense_edit') {
          uploadedEdits.add(jsonDecode(request.body) as Map<String, dynamic>);
          return http.Response('', 204, request: request);
        }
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
          if (rejectRefresh &&
              request.url.queryParameters['grant_type'] == 'refresh_token') {
            return http.Response(
              '{"code":"refresh_token_not_found","msg":"Refresh token is no longer valid"}',
              400,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          signInRequests++;
          if (allowTestSignIn) {
            final session = testSessionData();
            if (signInAsOtherAccount) {
              final user = session['user'] as Map<String, dynamic>;
              user['id'] = 'another-account';
              user['email'] = 'other@example.com';
            }
            return http.Response(
              jsonEncode(session),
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
    rejectRefresh = false;
    signInAsOtherAccount = false;
    uploadedEdits.clear();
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
    'creates an offline expense and reloads the split and owner balance',
    () async {
      final (master, detail) = await openTrip();
      final dialog = TransactionDialogCubit(detail, detail.state.item);
      final initial = dialog.state as TransactionDialogLoaded;
      addTearDown(initial.descriptionController.dispose);
      addTearDown(initial.currencyController.dispose);
      addTearDown(dialog.close);
      initial.descriptionController.text = 'Dinner';
      dialog.changePayer(0);
      dialog.updateTransactionValue('30,00');

      final operationsSaved = db
          .watch('SELECT * FROM operations')
          .firstWhere((rows) => rows.length == 3);
      final result = await dialog.addTransaction();
      expect(result.isSuccess, isTrue);
      await operationsSaved;

      await detail.fetchData();
      await master.fetchData();
      final item = detail.state.item;
      expect(item.history.single.description, 'Dinner');
      expect(item.members.map((member) => member.balance), [15, -15]);
      expect((detail.state as DetailViewLoaded).unbalanced, isTrue);
      expect((master.state as MasterViewLoaded).balance, 15);
    },
  );

  test(
    'settlement actions update sharing options and guard a balanced ledger',
    () async {
      final (_, detail) = await openTrip();
      final warning = detail.stream
          .where((state) => state is DetailViewShowSnackBar)
          .cast<DetailViewShowSnackBar>()
          .first;
      detail.showPayoffDialog();
      expect((await warning).message, noUnbalancedTransactions);
      expect(detail.state, isA<DetailViewLoaded>());

      await detail.addTransaction(
        Transaction(
          description: 'Dinner',
          itemId: 'trip',
          memberId: 'alex',
          value: 30,
          date: DateTime(2025, 6, 12),
        ),
        0,
        [
          {'listId': 1, 'id': 'sam', 'balance': 30.0},
        ],
      );
      detail.showPayoffDialog();
      expect(detail.state, isA<DetailViewPayoffDialog>());
      detail.changeWhatToShare([false, true, true]);
      expect((detail.state as DetailViewPayoffDialog).whatToShare, [
        false,
        true,
        true,
      ]);
      detail.dismissPayoffDialog();
      detail.showPastPayoffDialog('past-payoff');
      final past = detail.state as DetailViewPayoffDialog;
      expect(past.past, isTrue);
      expect(past.payoffId, 'past-payoff');
      detail.dismissPayoffDialog();
      detail.togglePieChart();
      expect((detail.state as DetailViewLoaded).showPieChart, isTrue);
      detail.togglePieChart(showPieChart: false);
      expect((detail.state as DetailViewLoaded).showPieChart, isFalse);
    },
  );

  test(
    'settles an offline expense and restores its balances after undo',
    () async {
      final (_, detail) = await openTrip();
      final expense = Transaction(
        id: 'dinner',
        description: 'Dinner',
        itemId: 'trip',
        memberId: 'alex',
        value: 30,
        date: DateTime(2025, 6, 12),
      );
      await detail.addTransaction(expense, 0, [
        {'listId': 1, 'id': 'sam', 'balance': 30.0},
      ]);
      await store.insertTransaction(expense);

      final settlementSaved = db
          .watch(
            'SELECT * FROM operations WHERE transaction_id != ?',
            parameters: [expense.id],
          )
          .firstWhere((rows) => rows.length == 2);
      detail.addPayoff();
      await settlementSaved;
      await detail.fetchData();

      final settled = detail.state.item;
      final payoff = settled.history.singleWhere(
        (entry) => entry.description == 'payoff',
      );
      final settledExpense = settled.history.singleWhere(
        (entry) => entry.id == expense.id,
      );
      expect(settledExpense.payoffId, payoff.id);
      expect(settled.members.map((member) => member.balance), [0, 0]);
      expect(payoff.operations.map((operation) => operation.value), [30, -30]);

      detail.showPastPayoffDialog(payoff.id);
      final settlementRemoved = db
          .watch(
            'SELECT id FROM transactions WHERE id = ?',
            parameters: [payoff.id],
          )
          .firstWhere((rows) => rows.isEmpty);
      await detail.deleteTransaction(
        payoff,
        payoffTransactions: [settledExpense],
      );
      await settlementRemoved;
      await detail.fetchData();

      final reopened = detail.state.item;
      expect(reopened.history.single.id, expense.id);
      expect(reopened.history.single.payoffId, isNull);
      expect(reopened.members.map((member) => member.balance), [30, -30]);
      expect(await store.getTransactionOperations(payoff.id), isEmpty);
    },
  );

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

  for (final sameAccount in [true, false]) {
    test(
      sameAccount
          ? 'rejected refresh preserves an expense edit through same-account sign-in'
          : 'rejected refresh keeps an old account edit out of the new account',
      () async {
        await openTrip();
        await startLocalSignedInSession();
        final expense = Transaction(
          id: 'fare-to-recover',
          description: 'Original fare',
          itemId: 'trip',
          memberId: 'alex',
          date: DateTime.utc(2025, 6, 12),
          value: 20,
          operations: [
            for (final (member, value) in [('alex', 20.0), ('sam', -20.0)])
              Operation(
                itemId: 'trip',
                memberId: member,
                transactionId: 'fare-to-recover',
                value: value,
              ),
          ],
        );
        await store.insertTransaction(expense);
        for (
          var pending = await db.getNextCrudTransaction();
          pending != null;
          pending = await db.getNextCrudTransaction()
        ) {
          await pending.complete();
        }
        await store.saveEditedTransaction(
          Transaction.copy(expense)
            ..description = 'Edited fare'
            ..value = 30
            ..operations = [
              for (final operation in expense.operations)
                Operation.copy(operation)
                  ..value = operation.value > 0 ? 30 : -30,
            ],
        );
        final queued = (await db.getNextCrudTransaction())!.crud.first;
        expect(queued.table, expenseEditsTable);

        final auth = Supabase.instance.client.auth;
        final uploader = BackendConnector(accountId: auth.currentUser!.id);
        rejectRefresh = true;
        await expectLater(auth.refreshSession(), throwsA(isA<AuthException>()));
        expect(auth.currentSession, isNull);
        await expectLater(uploader.uploadData(db), throwsStateError);
        expect((await db.getNextCrudTransaction())!.crud.first.id, queued.id);

        allowTestSignIn = true;
        signInAsOtherAccount = !sameAccount;
        await auth.signInWithPassword(
          email: sameAccount ? 'alex@example.com' : 'other@example.com',
          password: 'test-password',
        );
        if (!sameAccount) {
          await expectLater(uploader.uploadData(db), throwsStateError);
        }
        await store.login(synchronize: (_) async {});
        final pending = await db.getNextCrudTransaction();
        if (sameAccount) {
          expect(pending?.crud.first.id, queued.id);
          expect((await store.getItem('trip')).history.single.value, 30);
          await uploader.uploadData(db);
          await uploader.uploadData(db);
          expect(uploadedEdits.single['edit_id'], queued.id);
          expect(uploadedEdits.single['expense']['value'], 30);
          expect(
            (uploadedEdits.single['splits'] as List).map(
              (split) => split['value'],
            ),
            unorderedEquals([30, -30]),
          );
        } else {
          expect(pending, isNull);
          expect(await store.getItems(), isEmpty);
          expect(uploadedEdits, isEmpty);
        }
        expect(await db.getNextCrudTransaction(), isNull);
      },
    );
  }

  testWidgets(
    'an unbalanced group opens the new settlement dialog and can cancel',
    (tester) async {
      final detail = await prepareDetail(tester);
      await tester.runAsync(() async {
        final expense = Transaction(
          id: 'to-settle',
          itemId: 'trip',
          memberId: 'alex',
          description: 'Train tickets',
          value: 20,
          date: DateTime.utc(2025, 6, 12),
        );
        await detail.addTransaction(expense, 0, [
          {'listId': 1, 'id': 'sam', 'balance': 20.0},
        ]);
        await store.insertTransaction(expense);
        await detail.fetchData();
      });
      await showDetail(tester, detail);
      await tester.tap(find.byIcon(Icons.handshake).hitTestable());
      await tester.pumpAndSettle();
      expect(find.text(payoffDialogTitle), findsOneWidget);
      expect(
        tester.getTopLeft(find.text(payoffDialogTitle)).dx,
        tester.getTopLeft(find.byType(Paymap)).dx,
      );
      expect(
        detail.state,
        isA<DetailViewPayoffDialog>().having(
          (state) => state.past,
          'past',
          isFalse,
        ),
      );
      await tester.tap(find.text(dialogCancel).hitTestable());
      await tester.pumpAndSettle();
      expect(find.text(payoffDialogTitle), findsNothing);
      expect(detail.state.item.history.single.payoffId, isNull);
      expect(detail.state.item.members.map((member) => member.balance), [
        20,
        -20,
      ]);
    },
  );

  testWidgets('settlement history supports cancelling and confirming undo', (
    tester,
  ) async {
    final detail = await prepareDetail(tester);
    final payoff = Transaction.payoff(timestamp: DateTime.utc(2025, 6, 13))
      ..itemId = 'trip';
    await tester.runAsync(() async {
      final expense = Transaction(
        id: 'settled-dinner',
        itemId: 'trip',
        memberId: 'alex',
        description: 'Settled dinner',
        value: 30,
        date: DateTime.utc(2025, 6, 12),
      );
      await detail.addTransaction(expense, 0, [
        {'listId': 1, 'id': 'sam', 'balance': 30.0},
      ]);
      await store.insertTransaction(expense);
      await store.insertTransaction(payoff, payoffTransactions: [expense]);
      await detail.fetchData();
    });
    await showDetail(tester, detail);
    await tester.tap(find.byType(PayoffTile));
    await tester.pumpAndSettle();
    expect(find.text('Settled dinner'), findsOneWidget);
    final undo = find.byIcon(Icons.delete).hitTestable();
    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect(find.text(dismissDialogTitle), findsOneWidget);
    await tester.tap(find.text(dialogCancel));
    await tester.pumpAndSettle();
    expect(
      detail.state.item.history
          .singleWhere((entry) => entry.id == 'settled-dinner')
          .payoffId,
      payoff.id,
    );
    expect(detail.state.item.members.map((entry) => entry.balance), [0, 0]);

    await tester.tap(undo);
    await tester.pumpAndSettle();
    final confirm = tester.widget<TextButton>(
      find.widgetWithText(TextButton, dialogOk),
    );
    await tester.runAsync(() async {
      final restored = detail.stream.firstWhere(
        (state) => state.runtimeType == DetailViewLoaded,
      );
      confirm.onPressed!();
      await restored.timeout(const Duration(seconds: 5));
    });
    await tester.pumpAndSettle();
    expect(find.byType(PayoffTile), findsNothing);
    expect(find.text('Settled dinner'), findsOneWidget);
    expect(detail.state.item.members.map((entry) => entry.balance), [30, -30]);
    final saved = await tester.runAsync(() => store.getItem('trip'));
    expect(saved?.history.single.payoffId, isNull);
  });

  for (final signedIn in [false, true]) {
    test(
      'member identity moves the user balance when signed in is $signedIn',
      () async {
        final (_, detail) = await openTrip();
        final expense = Transaction(
          id: 'identity-expense',
          itemId: 'trip',
          memberId: 'alex',
          description: 'Dinner',
          value: 30,
          date: DateTime.utc(2025, 6, 12),
        );
        await detail.addTransaction(expense, 0, [
          {'listId': 1, 'id': 'sam', 'balance': 30.0},
        ]);
        await store.insertTransaction(expense);
        if (signedIn) await startLocalSignedInSession();
        await detail.fetchData();
        final sam = detail.state.item.members.firstWhere(
          (member) => member.id == 'sam',
        );
        expect(await store.getUserBalance(itemId: 'trip'), 30);
        detail.showMemberDialog(sam);
        await detail.setMemberIsMe(sam, true);
        final reloaded = await store.getItem('trip');
        expect(reloaded.members.map((member) => member.email), [
          '',
          signedIn ? 'alex@example.com' : 'thisIsMe',
        ]);
        expect(await store.getUserBalance(itemId: 'trip'), -30);
        await detail.setMemberIsMe(sam, false);
        expect(await store.getUserBalance(itemId: 'trip'), 0);
      },
    );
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

  test(
    'a refund conserves cents and reloads with the payer operation first',
    () async {
      final (_, detail) = await openTrip();
      await store.insertMember(
        Member(id: 'taylor', itemId: 'trip', name: 'Taylor', color: 3),
      );
      await detail.fetchData();
      final dialog = TransactionDialogCubit(detail, detail.state.item);
      final state = dialog.state as TransactionDialogLoaded;
      addTearDown(state.descriptionController.dispose);
      addTearDown(state.currencyController.dispose);
      addTearDown(dialog.close);
      state.descriptionController.text = 'Refund';
      dialog.changePayer(0);
      dialog.updateTransactionValue('-10,00');
      final writes = db
          .watch('SELECT id FROM operations')
          .firstWhere((rows) => rows.length == 4);
      expect((await dialog.addTransaction()).isSuccess, isTrue);
      await writes;
      await detail.fetchData();
      final item = detail.state.item;
      expect(item.history.single.operations.first.memberId, 'alex');
      expect(
        item.history.single.operations.map((operation) => operation.value),
        [-10, 3.33, 3.33, 3.34],
      );
      expect(
        item.members
            .map((member) => member.balance * 100)
            .map((value) => value.round()),
        [-666, 333, 333],
      );
      final editor = TransactionDialogCubit.edit(
        detail,
        item,
        item.history.single,
      );
      addTearDown(editor.close);
      final edit = editor.state as TransactionDialogEdit;
      addTearDown(edit.descriptionController.dispose);
      addTearDown(edit.currencyController.dispose);
      expect(edit.memberBalances, [-3.34, -3.33, -3.33]);
    },
  );

  test(
    'editing a settled expense leaves the current balances unchanged',
    () async {
      final (_, detail) = await openTrip();
      final expense = Transaction(
        id: 'meal',
        itemId: 'trip',
        description: 'Dinner',
        memberId: 'alex',
        date: DateTime.utc(2025, 6, 12),
        value: 20,
        operations: [
          Operation(
            itemId: 'trip',
            memberId: 'alex',
            transactionId: 'meal',
            value: 20,
          ),
          Operation(
            itemId: 'trip',
            memberId: 'sam',
            transactionId: 'meal',
            value: -20,
          ),
        ],
      );
      await store.insertTransaction(expense);
      final payoff = Transaction.payoff(timestamp: DateTime.utc(2025, 6, 13))
        ..itemId = 'trip';
      await store.insertTransaction(payoff, payoffTransactions: [expense]);
      await detail.fetchData();
      final original = detail.state.item.history.singleWhere(
        (t) => t.id == expense.id,
      );
      final editor = TransactionDialogCubit.edit(
        detail,
        detail.state.item,
        original,
      );
      final state = editor.state as TransactionDialogEdit;
      addTearDown(editor.close);
      addTearDown(state.descriptionController.dispose);
      addTearDown(state.currencyController.dispose);
      editor.changePayer(1);
      editor.updateTransactionValue('30,00');

      expect((await editor.editTransaction()).isSuccess, isTrue);
      final updated = detail.state.item.history.singleWhere(
        (t) => t.id == expense.id,
      );
      expect(updated.payoffId, payoff.id);
      expect(updated.memberId, 'sam');
      expect(updated.value, 30);
      expect(detail.state.item.members.map((member) => member.balance), [0, 0]);
    },
  );

  test(
    'undo rejects a settlement that contains an expense for a deleted member',
    () async {
      final (_, detail) = await openTrip();
      final expense = Transaction(
        id: 'meal',
        itemId: 'trip',
        description: 'Dinner',
        memberId: 'alex',
        date: DateTime.utc(2025, 6, 12),
        value: 20,
        operations: [
          Operation(
            itemId: 'trip',
            memberId: 'alex',
            transactionId: 'meal',
            value: 20,
          ),
          Operation(
            itemId: 'trip',
            memberId: 'sam',
            transactionId: 'meal',
            value: -20,
          ),
        ],
      );
      await store.insertTransaction(expense);
      final payoff = Transaction.payoff(timestamp: DateTime.utc(2025, 6, 13))
        ..itemId = 'trip';
      await store.insertTransaction(payoff, payoffTransactions: [expense]);
      await store.markMemberDeleted(detail.state.item.members.last);
      await detail.fetchData();
      detail.showPastPayoffDialog(payoff.id);

      final warning = detail.stream
          .where((event) => event is DetailViewShowSnackBar)
          .cast<DetailViewShowSnackBar>()
          .first;
      await detail.deleteTransaction(payoff, payoffTransactions: [expense]);
      expect((await warning).message, contains('deleted members'));
      final saved = await store.getItem('trip');
      expect(
        saved.history.map((entry) => entry.id),
        containsAll([expense.id, payoff.id]),
      );
      expect(
        saved.history.singleWhere((entry) => entry.id == expense.id).payoffId,
        payoff.id,
      );
    },
  );

  test('validates new group title and members before saving', () async {
    final (master, _) = await openTrip();
    master.showItemDialog();
    expect((await master.addItem()).message, enterTitle);
    master.updateItemTitle('Weekend');
    master.addMember(1, 'Alex');
    expect((await master.addItem()).message, addMin2Members);
    master.dismissItemDialog();
    expect((master.state as MasterViewLoaded).items.map((item) => item.name), [
      'Trip',
    ]);
  });

  testWidgets(
    'an initial App Links invitation opens the correct group invitation',
    (tester) async {
      const channel = MethodChannel('com.llfbandit.app_links/messages');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method != 'getInitialLink') return null;
        return 'splizz://de.tmc.splizz?id=invitation-42';
      });
      final master = MasterViewCubit(prefs);
      addTearDown(master.close);
      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider.value(value: master, child: MasterView()),
        ),
      );
      await waitForWidget(tester, find.text(invitedToSplizz2));
      expect(
        (master.state as MasterViewInvitationDialog).permissionId,
        'invitation-42',
      );
      await tester.tap(find.text(dialogCancel));
      await waitForWidget(tester, find.text(noItemsInList));
      expect(find.text(invitedToSplizz2), findsNothing);
    },
  );

  testWidgets('a link-plugin error does not block the next valid invitation', (
    tester,
  ) async {
    const messages = MethodChannel('com.llfbandit.app_links/messages');
    const events = 'com.llfbandit.app_links/events';
    const codec = StandardMethodCodec();
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(messages, (call) async {
      if (call.method == 'getInitialLink') {
        throw PlatformException(code: 'initial_link_unavailable');
      }
      return null;
    });
    final master = MasterViewCubit(prefs);
    addTearDown(master.close);
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider.value(value: master, child: MasterView()),
      ),
    );
    await waitForWidget(tester, find.text(noItemsInList));

    await messenger.handlePlatformMessage(
      events,
      codec.encodeErrorEnvelope(code: 'link_event_unavailable'),
      null,
    );
    await messenger.handlePlatformMessage(
      events,
      codec.encodeSuccessEnvelope('https://example.com/splizz?id=ignored'),
      null,
    );
    await tester.pumpAndSettle();
    expect(find.text(invitedToSplizz2), findsNothing);
    expect(find.text(noItemsInList), findsOneWidget);

    await messenger.handlePlatformMessage(
      events,
      codec.encodeSuccessEnvelope('https://tmc.tiedl.rocks/splizz?id=valid'),
      null,
    );
    await waitForWidget(tester, find.text(invitedToSplizz2));
    expect((master.state as MasterViewInvitationDialog).permissionId, 'valid');
    expect(tester.takeException(), isNull);
  });

  for (final fullAccess in [true, false]) {
    test(
      fullAccess
          ? 'deleting a group removes its ledger and grants'
          : 'leaving a group removes only the current member grant',
      () async {
        final (master, detail) = await openTrip();
        final expense = Transaction(
          id: 'fare',
          itemId: 'trip',
          memberId: 'alex',
          description: 'Fare',
          date: DateTime.utc(2025, 6, 12),
          value: 10,
          operations: [
            Operation(
              itemId: 'trip',
              transactionId: 'fare',
              memberId: 'alex',
              value: 10,
            ),
            Operation(
              itemId: 'trip',
              transactionId: 'fare',
              memberId: 'sam',
              value: -10,
            ),
          ],
        );
        await store.insertTransaction(expense);
        await startLocalSignedInSession();
        await db.execute(
          'UPDATE shared SET full_access = ? WHERE item_id = ? AND user_id = ?',
          [fullAccess ? 1 : 0, 'trip', 'alex'],
        );
        await db.execute(
          'INSERT INTO shared (id, item_id, user_id, full_access) VALUES (?, ?, ?, ?)',
          ['other-grant', 'trip', 'other-user', fullAccess ? 0 : 1],
        );
        await db.execute(
          'INSERT INTO items (name, image, timestamp, id) VALUES (?, ?, ?, ?)',
          Item(id: 'other-trip', name: 'Other group').toMap().values.toList(),
        );
        await db.execute(
          'INSERT INTO shared (id, item_id, user_id, full_access) VALUES (?, ?, ?, ?)',
          ['unrelated', 'other-trip', 'alex', 1],
        );
        await master.fetchData();

        await master.deleteItem(
          (master.state as MasterViewLoaded).items.singleWhere(
            (item) => item.id == detail.state.item.id,
          ),
        );
        expect(
          (master.state as MasterViewLoaded).items.map((item) => item.id),
          ['other-trip'],
        );

        for (final (table, key, count) in [
          ('items', 'id', 1),
          ('members', 'item_id', 2),
          ('transactions', 'item_id', 1),
          ('operations', 'item_id', 2),
        ]) {
          expect(
            await db.getAll('SELECT id FROM $table WHERE $key = ?', ['trip']),
            hasLength(fullAccess ? 0 : count),
            reason: table,
          );
        }
        expect(
          (await db.getAll('SELECT id FROM shared ORDER BY id'))
              .map((row) => row['id']),
          fullAccess ? ['unrelated'] : ['other-grant', 'unrelated'],
        );
      },
    );
  }

  for (final (scenario, email, expired, claimed, message) in [
    ('valid', 'alex@example.com', false, false, null),
    ('expired', 'alex@example.com', true, false, notAuthorized),
    ('wrong account', 'someone@example.com', false, false, notAuthorized),
    ('already accepted', 'alex@example.com', false, true, null),
  ]) {
    testWidgets('invitation from a link handles the $scenario case', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await startLocalSignedInSession();
        await db.execute(
          'INSERT INTO items (name, image, timestamp, id) VALUES (?, ?, ?, ?)',
          Item(
            id: 'invited-trip',
            name: 'Invited group',
          ).toMap().values.toList(),
        );
        await db.execute(
          'INSERT INTO shared (id, item_id, user_email, user_id, full_access, expiration_date) VALUES (?, ?, ?, ?, ?, ?)',
          [
            'invitation',
            'invited-trip',
            email,
            claimed ? 'alex' : null,
            0,
            claimed
                ? null
                : DateTime.now()
                      .toUtc()
                      .add(Duration(days: expired ? -1 : 1))
                      .toIso8601String(),
          ],
        );
      });
      const channel = MethodChannel('com.llfbandit.app_links/messages');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method != 'getInitialLink') return null;
        return 'https://tmc.tiedl.rocks/splizz?id=invitation';
      });
      await tester.pumpWidget(MyApp(sharedPreferences: prefs));
      await waitForWidget(tester, find.text(invitedToSplizz2));
      final master = tester
          .element(find.byType(MasterView, skipOffstage: false))
          .read<MasterViewCubit>();
      final confirm = tester.widget<TextButton>(
        find.widgetWithText(TextButton, dialogOk),
      );
      await tester.runAsync(() async {
        final refreshed = master.stream.firstWhere(
          (state) => state is MasterViewLoaded,
        );
        confirm.onPressed!();
        await refreshed.timeout(const Duration(seconds: 5));
      });
      await tester.pumpAndSettle();
      if (message != null) {
        expect(find.text(message), findsOneWidget);
        await tester.pump(const Duration(seconds: 6));
      } else {
        expect(find.text('Invited group'), findsOneWidget);
        expect(find.text(itemAlreadyAdded), findsNothing);
      }
      final grant = await tester.runAsync(
        () => db.get("SELECT * FROM shared WHERE id = 'invitation'"),
      );
      expect(grant?['user_id'], message == null || claimed ? 'alex' : null);
      expect(
        grant?['expiration_date'],
        message == null || claimed ? isNull : isNotNull,
      );
      expect(grant?['full_access'], 0);
      expect(find.text(invitedToSplizz2), findsNothing);
      expect(master.state, isA<MasterViewLoaded>());
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('a newly joined group appears when its PowerSync rows arrive', (
    tester,
  ) async {
    await tester.runAsync(startLocalSignedInSession);
    const channel = MethodChannel('com.llfbandit.app_links/messages');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      return call.method == 'getInitialLink'
          ? 'splizz://de.tmc.splizz?id=delayed-link'
          : null;
    });
    await tester.pumpWidget(MyApp(sharedPreferences: prefs));
    await waitForWidget(tester, find.text(invitedToSplizz2));
    final confirm = tester.widget<TextButton>(
      find.widgetWithText(TextButton, dialogOk),
    );
    await tester.runAsync(() async => confirm.onPressed!());
    await waitForWidget(tester, find.text(noItemsInList));
    expect(find.text('Newly synced group'), findsNothing);

    await tester.runAsync(
      () => db.execute(
        'INSERT INTO items (name, image, timestamp, id) VALUES (?, ?, ?, ?)',
        Item(
          id: 'delayed-group',
          name: 'Newly synced group',
        ).toMap().values.toList(),
      ),
    );
    await waitForWidget(tester, find.text('Newly synced group').hitTestable());
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'members without full access can add and edit expenses but cannot manage the group',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(480, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final detail = await prepareDetail(tester);
      await tester.runAsync(() async {
        await store.insertTransaction(
          Transaction(
            id: 'readonly-expense',
            itemId: 'trip',
            memberId: 'alex',
            description: 'Dinner',
            date: DateTime.utc(2025, 6, 12),
            value: 10,
            operations: [
              Operation(
                itemId: 'trip',
                memberId: 'alex',
                transactionId: 'readonly-expense',
                value: 10,
              ),
              Operation(
                itemId: 'trip',
                memberId: 'sam',
                transactionId: 'readonly-expense',
                value: -10,
              ),
            ],
          ),
        );
        await restoreTestSession();
        await store.login(synchronize: (_) async {});
        await db.execute(
          'UPDATE shared SET full_access = 0 WHERE item_id = ?',
          ['trip'],
        );
        await detail.fetchData();
      });
      await showDetail(tester, detail);
      expect(detail.state.item.owner, isFalse);
      expect(find.byIcon(Icons.share).hitTestable(), findsNothing);
      expect(find.byIcon(Icons.edit).hitTestable(), findsNothing);
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      if (AppConfig.isDebug) {
        await tester.tap(find.byIcon(Icons.add).hitTestable());
        await tester.pumpAndSettle();
      }
      final expenseDialog = find.byType(TransactionDialog);
      expect(expenseDialog, findsOneWidget);
      final create = tester
          .element(expenseDialog)
          .read<TransactionDialogCubit>();
      final created = await tester.runAsync(() async {
        (create.state as TransactionDialogLoaded).descriptionController.text =
            'Coffee by member';
        create.changePayer(0);
        create.updateTransactionValue('8,00');
        return create.addTransaction();
      });
      expect(created?.isSuccess, isTrue);
      final newExpense = await tester.runAsync(
        () => db.get('SELECT value FROM transactions WHERE description = ?', [
          'Coffee by member',
        ]),
      );
      expect(newExpense?['value'], 8);
      Navigator.of(tester.element(expenseDialog)).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dinner'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byIcon(Icons.pie_chart));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.pie_chart).hitTestable(), findsOneWidget);
      expect(find.byIcon(Icons.edit).hitTestable(), findsOneWidget);
      expect(find.byType(DismissTile), findsNothing);
      await tester.tap(find.byIcon(Icons.edit).hitTestable());
      await tester.pumpAndSettle();
      expect(expenseDialog, findsOneWidget);
      final edit = tester.element(expenseDialog).read<TransactionDialogCubit>();
      final saved = await tester.runAsync(() async {
        (edit.state as TransactionDialogEdit).descriptionController.text =
            'Dinner edited by member';
        return edit.editTransaction();
      });
      expect(saved?.isSuccess, isTrue);
      final editedExpense = await tester.runAsync(
        () => db.get('SELECT description FROM transactions WHERE id = ?', [
          'readonly-expense',
        ]),
      );
      expect(editedExpense?['description'], 'Dinner edited by member');
      Navigator.of(tester.element(expenseDialog)).pop();
      await tester.pumpAndSettle();
      await tester.tap(
        find
            .descendant(
              of: find.byType(DetailviewMemberBar),
              matching: find.text('Sam'),
            )
            .hitTestable(),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, active))
            .onChanged,
        isNull,
      );
      expect(find.byIcon(Icons.delete).hitTestable(), findsNothing);

      final dinner = detail.state.item.history.singleWhere(
        (expense) => expense.id == 'readonly-expense',
      );
      await detail.deleteTransaction(dinner);
      expect(dinner.deleted, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await Supabase.instance.client.auth.signOut(scope: SignOutScope.local);
        await db.disconnectAndClear();
        await db.updateSchema(localSchema);
      });
    },
  );

  testWidgets(
    'sharing offline prompts for sign-in and cancel returns to the group',
    (tester) async {
      final detail = await prepareDetail(tester);
      await showDetail(tester, detail);
      await tester.tap(find.byIcon(Icons.share));
      await tester.pumpAndSettle();
      expect(find.text(wannaSignIn), findsOneWidget);
      await tester.tap(find.text(dialogCancel));
      await tester.pumpAndSettle();
      expect(find.text('Trip'), findsOneWidget);
      expect(detail.state.runtimeType, DetailViewLoaded);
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
      await tester.tap(find.descendant(
        of: find.widgetWithText(ListTile, fullAccess),
        matching: find.byType(Switch),
      ));
      await tester.pumpAndSettle();
      expect((detail.state as DetailViewShareDialog).fullAccess, isTrue);
      await tester.pump(const Duration(seconds: 3));

      final emailField = find.widgetWithText(
        TextField,
        optionalInvitationEmail,
      );
      final confirm = find.widgetWithText(TextButton, dialogOk);
      Future<void> shareLink() async {
        final button = tester.widget<TextButton>(confirm);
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
      expect(sharedLinks.single, endsWith('/?invite=${invitation['id']}'));
      await tester.enterText(emailField, '  ');
      rejectReusableInvite = true;
      await shareLink();
      expect(find.text(notAuthorized), findsOneWidget);
      expect(sharedLinks, hasLength(1));
      rejectReusableInvite = false;
      await shareLink();
      expect(sharedLinks.last, endsWith('/?invite=reusable-link-token'));
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await Supabase.instance.client.auth.signOut(scope: SignOutScope.local);
        await db.disconnectAndClear();
        await db.updateSchema(localSchema);
      });
    },
  );

  testWidgets(
    'home route debug actions create a sample and reset the visible list',
    (tester) async {
      if (!AppConfig.isDebug) return;
      final (originalMaster, _) = (await tester.runAsync(openTrip))!;
      expect((originalMaster.state as MasterViewLoaded).items, hasLength(1));
      await tester.pumpWidget(MyApp(sharedPreferences: prefs));
      await waitForWidget(tester, find.text('Trip'));
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      navigator.pushNamed('/home');
      await waitForWidget(tester, find.text('Trip').hitTestable());
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.bug_report).hitTestable());
      await waitForWidget(
        tester,
        find.textContaining(RegExp(r'^Test ')).hitTestable(),
      );
      final persisted = await tester.runAsync(store.getItems);
      expect(persisted, hasLength(2));
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.remove).hitTestable());
      await waitForWidget(tester, find.text(noItemsInList));
      expect(await tester.runAsync(store.getItems), hasLength(2));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('group row swipe removes only the selected group', (
    tester,
  ) async {
    final (master, _) = (await tester.runAsync(openTrip))!;
    await tester.runAsync(() async {
      await db.execute(
        'INSERT INTO items (name, image, timestamp, id) VALUES (?, ?, ?, ?)',
        Item(id: 'keep-group', name: 'Keep group').toMap().values.toList(),
      );
      await master.fetchData();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider.value(value: master, child: MasterView()),
      ),
    );
    final row = find.ancestor(
      of: find.text('Trip'),
      matching: find.byType(DismissTile),
    );
    await tester.drag(row, const Offset(-240, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text(dismissText).hitTestable());
    await tester.pump();
    for (
      var attempt = 0;
      attempt < 30 && find.text('Trip').evaluate().isNotEmpty;
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.text('Trip'), findsNothing);
    expect(find.text('Keep group'), findsOneWidget);
    expect((await tester.runAsync(store.getItems))?.single.id, 'keep-group');
  });

  if (AppConfig.simulateRelease) {
    testWidgets('release group and expense buttons open their editors', (
      tester,
    ) async {
      final (master, detail) = (await tester.runAsync(openTrip))!;
      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider.value(value: master, child: MasterView()),
        ),
      );
      await tester.tap(find.byTooltip(addItem));
      await tester.pumpAndSettle();
      expect(find.byType(ItemDialog), findsOneWidget);
      await tester.tap(find.text(dialogCancel).hitTestable());
      await tester.pumpAndSettle();

      await showDetail(tester, detail);
      await tester.tap(find.byTooltip(addTransaction));
      await tester.pumpAndSettle();
      expect(find.byType(TransactionDialog), findsOneWidget);
    });
  }

  testWidgets('master list shows the empty offline state', (tester) async {
    final master = await tester.runAsync(() async {
      final master = MasterViewCubit(prefs);
      addTearDown(master.close);
      await master.stream.firstWhere((state) => state is MasterViewLoaded);
      return master;
    });
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider.value(value: master!, child: MasterView()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(noItemsInList), findsOneWidget);
  });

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

  testWidgets(
    'detail search normalizes case and spacing and restores all rows',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(480, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final detail = await tester.runAsync(() async {
        final (_, detail) = await openTrip();
        for (final description in ['Lunch', 'Dinner']) {
          await detail.addTransaction(
            Transaction(
              description: description,
              memberId: 'alex',
              value: 10,
              date: DateTime(2025, 6, 12),
            ),
            0,
            [
              {'listId': 1, 'id': 'sam', 'balance': 10.0},
            ],
          );
        }
        return detail;
      });
      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider.value(value: detail!, child: const DetailView()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Lunch'), findsOneWidget);
      expect(find.text('Dinner'), findsOneWidget);
      await tester.tap(find.byTooltip(searchTransactions));
      await tester.pumpAndSettle();
      final search = find.widgetWithText(TextField, searchTransactions);
      await tester.enterText(search, '   dInNeR   ');
      await tester.pumpAndSettle();
      expect(find.text('Dinner'), findsOneWidget);
      expect(find.text('Lunch'), findsNothing);
      await tester.enterText(search, 'breakfast');
      await tester.pumpAndSettle();
      expect(find.text(noMatchingTransactions), findsOneWidget);
      await tester.tap(find.byTooltip(closeTransactionSearch));
      await tester.pumpAndSettle();
      expect(find.text('Lunch'), findsOneWidget);
      expect(find.text('Dinner'), findsOneWidget);
    },
  );

  testWidgets('dismissing Add Member restores Edit and Share', (tester) async {
    final detail = await prepareDetail(tester);
    await tester.runAsync(() async {
      await startLocalSignedInSession();
      await detail.fetchData();
    });
    await showDetail(tester, detail);
    final add = find.descendant(
      of: find.byType(DetailviewMemberBar),
      matching: find.byIcon(Icons.add),
    );

    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(find.byType(AddMemberDialog), findsOneWidget);
    await tester.tap(find.text(dialogCancel));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(editGroup));
    await tester.pumpAndSettle();
    expect(detail.state, isA<DetailViewEditMode>());
    await tester.tap(find.byIcon(Icons.cancel_outlined));
    await tester.pumpAndSettle();

    await tester.tap(add);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.share));
    await tester.pumpAndSettle();
    expect(find.byType(ShareDialog), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('adds, renames, deactivates and deletes a balanced member', (
    tester,
  ) async {
    final detail = await prepareDetail(tester);
    await showDetail(tester, detail);
    final memberBar = find.byType(DetailviewMemberBar);
    await tester.tap(
      find.descendant(of: memberBar, matching: find.byIcon(Icons.add)),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AddMemberDialog), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Taylor');
    await tester.tap(find.byIcon(Icons.color_lens));
    await tester.pumpAndSettle();
    tester
        .widget<BlockPicker>(find.byType(BlockPicker))
        .onColorChanged(colormap[2]);
    await tester.pumpAndSettle();
    await tester.tap(find.text(dialogOk));
    await waitForWidget(
      tester,
      find.descendant(of: memberBar, matching: find.text('Taylor')),
    );

    final added = await tester.runAsync(() => store.getMembers(id: 'trip'));
    expect(
      added!.singleWhere((member) => member.name == 'Taylor').color,
      colormap[2].toARGB32(),
    );
    await tester.tap(find.text('Taylor'));
    await tester.pumpAndSettle();
    final dialog = find.byType(MemberDialog);
    await tester.tap(
      find.descendant(of: dialog, matching: find.byIcon(Icons.edit)),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(of: dialog, matching: find.byType(TextField)),
      'Jordan',
    );
    await tester.tap(find.byIcon(Icons.color_lens));
    await tester.pumpAndSettle();
    tester
        .widget<BlockPicker>(find.byType(BlockPicker))
        .onColorChanged(colormap[5]);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.check_circle));
    await waitForWidget(
      tester,
      find.descendant(of: dialog, matching: find.byIcon(Icons.edit)),
    );

    final activitySwitch = find.descendant(
      of: find.widgetWithText(SwitchListTile, active),
      matching: find.byType(Switch),
    );
    await tester.ensureVisible(activitySwitch);
    await tester.tap(activitySwitch);
    await waitForWidget(
      tester,
      find.byWidgetPredicate(
        (widget) =>
            widget is SwitchListTile &&
            widget.title is Text &&
            (widget.title as Text).data == active &&
            !widget.value,
      ),
    );
    expect(
      tester
          .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, active))
          .value,
      isFalse,
    );
    final renamed = await tester.runAsync(() => store.getMembers(id: 'trip'));
    final jordan = renamed!.singleWhere((member) => member.name == 'Jordan');
    expect(jordan.active, isFalse);
    expect(jordan.color, colormap[5].toARGB32());

    await tester.tap(
      find.descendant(of: dialog, matching: find.byIcon(Icons.delete)),
    );
    await tester.pumpAndSettle();
    expect(find.text(deleteMemberDialogTitle), findsOneWidget);
    await tester.tap(find.text(dialogDeleteButton));
    await waitForWidget(tester, find.text('Sam').hitTestable());
    final saved = await tester.runAsync(() => store.getMembers(id: 'trip'));
    expect(
      saved!.singleWhere((member) => member.id == jordan.id).deleted,
      isTrue,
    );
    expect(find.text('Jordan'), findsNothing);
  });

  test(
    'deleting an unsettled expense preserves history and clears its balance',
    () async {
      final (_, detail) = await openTrip();
      final expense = Transaction(
        itemId: 'trip',
        memberId: 'alex',
        description: 'Bus',
        date: DateTime.utc(2025, 6, 12),
        value: 12,
      );
      await detail.addTransaction(expense, 0, [
        {'listId': 1, 'id': 'sam', 'balance': 12.0},
      ]);
      await store.insertTransaction(expense);
      expect(detail.state.item.members.map((member) => member.balance), [
        12,
        -12,
      ]);

      await detail.deleteTransaction(expense);

      final saved = await store.getItem('trip');
      expect(saved.history.single.id, expense.id);
      expect(saved.history.single.deleted, isTrue);
      expect(saved.history.single.operations, hasLength(2));
      expect(saved.members.map((member) => member.balance), [0, 0]);
    },
  );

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

  test(
    'debug sample creation persists a group and a balanced expense',
    () async {
      final (master, detail) = await openTrip();
      await master.addDebugItem();
      final generated = (master.state as MasterViewLoaded).items.singleWhere(
        (item) => item.id != 'trip',
      );
      expect(generated.name, startsWith('Test '));
      final saved = await store.getItem(generated.id);
      expect(saved.image, isNotEmpty);
      expect(saved.members.length, inInclusiveRange(2, 7));
      expect(
        saved.members.every((member) => member.itemId == saved.id),
        isTrue,
      );
      await detail.addDebugTransaction();
      final trip = await store.getItem('trip');
      expect(trip.history.single.value, 22);
      expect(trip.history.single.operations.map((entry) => entry.value), [
        22,
        -11,
        -11,
      ]);
      expect(
        trip.members.map((entry) => entry.balance),
        unorderedEquals([11, -11]),
      );
    },
  );

  Future<void>? goldenFonts;

  Future<void> pumpVisualScreen(WidgetTester tester, Widget screen) async {
    await tester.runAsync(
      () => goldenFonts ??= Future.wait([
        (FontLoader('Golden Roboto')..addFont(
              File('test/support/fonts/Roboto-Regular.ttf')
                  .readAsBytes()
                  .then(ByteData.sublistView),
            ))
            .load(),
        (FontLoader(
          'MaterialIcons',
        )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load(),
      ]),
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('visual screen'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: lightTheme.copyWith(
            textTheme: lightTheme.textTheme.apply(fontFamily: 'Golden Roboto'),
            primaryTextTheme: lightTheme.primaryTextTheme.apply(
              fontFamily: 'Golden Roboto',
            ),
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(1.4)),
            child: child!,
          ),
          home: screen,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('visual checkpoint: expanded expense editor at narrow width', (
    tester,
  ) async {
    final detail = await prepareDetail(tester);
    final editor = TransactionDialogCubit(detail, detail.state.item);
    addTearDown(editor.close);
    final state = editor.state as TransactionDialogLoaded;
    addTearDown(state.descriptionController.dispose);
    addTearDown(state.currencyController.dispose);
    state.descriptionController.text = 'Dinner';
    state.currencyController.text = '24,00';
    state.date[2] = DateTime(2025, 6, 12);
    editor.changePayer(0);
    editor.updateTransactionValue('24,00');
    final expanding = editor.showMore();
    await tester.pump(const Duration(milliseconds: 100));
    await expanding;
    await pumpVisualScreen(
      tester,
      BlocProvider.value(value: editor, child: const TransactionDialog()),
    );
    expect(find.byType(ExtendedContent), findsOneWidget);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await expectLater(
      find.byKey(const ValueKey('visual screen')),
      matchesGoldenFile('goldens/expense-editor-narrow.png'),
    );
  });

  testWidgets('visual checkpoint: photo-less group editor at narrow width', (
    tester,
  ) async {
    final detail = await prepareDetail(tester);
    await pumpVisualScreen(
      tester,
      BlocProvider.value(value: detail, child: const DetailView()),
    );
    await tester.tap(find.byIcon(Icons.edit));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.image), findsOneWidget);
    await expectLater(
      find.byKey(const ValueKey('visual screen')),
      matchesGoldenFile('goldens/group-editor-narrow.png'),
    );
  });

  testWidgets('visual checkpoint: share dialog at narrow width', (
    tester,
  ) async {
    final detail = await prepareDetail(tester);
    await tester.runAsync(() async {
      await startLocalSignedInSession();
      await detail.fetchData();
    });
    await pumpVisualScreen(
      tester,
      BlocProvider.value(value: detail, child: const DetailView()),
    );
    await tester.tap(find.byIcon(Icons.share));
    await tester.pumpAndSettle();
    expect(find.byType(ShareDialog), findsOneWidget);
    await expectLater(
      find.byKey(const ValueKey('visual screen')),
      matchesGoldenFile('goldens/share-dialog-narrow.png'),
    );
    final guestTile = find.widgetWithText(ListTile, 'Guest link');
    await tester.tap(find.text('Guest link'));
    await tester.pumpAndSettle();
    expect(find.text(optionalInvitationEmail), findsOneWidget);
    await tester.tap(find.descendant(
      of: guestTile,
      matching: find.byType(Switch),
    ));
    await tester.pumpAndSettle();
    expect(find.text(optionalInvitationEmail), findsNothing);
    expect(find.text(fullAccess), findsNothing);
    await tester.tap(find.byTooltip('Manage guest access'));
    await tester.pumpAndSettle();
    final disableGuestLink = find.text('Disable guest link');
    expect(disableGuestLink, findsOneWidget);
    expect(
      find.ancestor(
        of: disableGuestLink,
        matching: find.byWidgetPredicate(
          (widget) => widget is Material &&
              widget.clipBehavior == Clip.antiAlias &&
              widget.shape == const RoundedRectangleBorder(
                borderRadius: BorderRadius.all(Radius.circular(20)),
              ),
        ),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Remove guests'));
    await tester.pumpAndSettle();
    final confirmation = find.widgetWithText(CustomDialog, 'Remove guest access?');
    expect(confirmation, findsOneWidget);
    final warning = find.text('This also disables the guest link.');
    expect(warning, findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Remove guest access?')).dx,
      tester.getTopLeft(warning).dx,
    );
    await tester.tap(find.descendant(
      of: confirmation,
      matching: find.text(dialogCancel),
    ));
    await tester.pumpAndSettle();
    expect(confirmation, findsNothing);
    expect(find.byType(ShareDialog), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a group without a photo can enter and cancel edit mode', (
    tester,
  ) async {
    final detail = await prepareDetail(tester);
    await showDetail(tester, detail);
    expect(find.byIcon(Icons.image_not_supported), findsOneWidget);
    await tester.tap(find.byIcon(Icons.edit));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.camera_alt), findsOneWidget);
    expect(find.byIcon(Icons.image), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Cancelled name');
    await tester.tap(find.byIcon(Icons.cancel_outlined));
    await tester.pumpAndSettle();
    expect(find.text('Trip'), findsOneWidget);
    expect(find.text('Cancelled name'), findsNothing);
    expect(find.byIcon(Icons.image_not_supported), findsOneWidget);
  });

  testWidgets('blocks member deletion when a balance is outstanding', (
    tester,
  ) async {
    final detail = await prepareDetail(tester);
    detail.state.item.members.first.balance = 12;
    await showDetail(tester, detail);
    await tester.tap(find.text('Alex'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(MemberDialog),
        matching: find.byIcon(Icons.delete),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(cannotDeleteNonZeroBalance), findsOneWidget);
    expect(find.text(deleteMemberDialogTitle), findsNothing);
    expect(detail.state.item.members.first.deleted, isFalse);
    await tester.pump(const Duration(seconds: 3));
  });

  test('custom group photo and member color persist, then the photo can be replaced and removed', () async {
    final colors = List<Color>.of(colormap);
    addTearDown(() => colormap.setAll(0, colors));
    final master = MasterViewCubit(prefs);
    addTearDown(master.close);
    await master.stream.firstWhere((state) => state is MasterViewLoaded);
    master.showItemDialog();
    master.updateItemTitle('Photo group');
    master.addMember(1, 'Alex');
    master.addMember(2, 'Sam');
    master.showColorPicker(1);
    master.changeColorMap(colors[4]);
    master.showImagePicker();
    final pickerBeforeCancel = master.state;
    master.setImage(null);
    expect(master.state, same(pickerBeforeCancel));
    final initialFile = File('images/image_1.jpg');
    final cropped = master.stream.firstWhere(
      (state) => state is MasterViewItemDialogImagePicker && state.image == 0,
    );
    master.setImage(CroppedFile(initialFile.path));
    await cropped;
    master.dismissImagePicker();
    expect((await master.addItem()).isSuccess, isTrue);

    final created = (master.state as MasterViewLoaded).items.single;
    final original = await store.getItem(created.id);
    expect(original.image, await initialFile.readAsBytes());
    expect(
      original.members.firstWhere((member) => member.name == 'Alex').color,
      colors[4].toARGB32(),
    );

    final detail = DetailViewCubit(original, masterViewCubit: master);
    addTearDown(detail.close);
    await detail.stream.firstWhere((state) => state is DetailViewLoaded);
    detail.toggleEditMode();
    final replacement = File('images/image_2.jpg');
    await detail.changeImage(CroppedFile(replacement.path));
    await detail.updateItem();
    await master.fetchData();
    final updated = await store.getItem(created.id);
    expect(updated.image, await replacement.readAsBytes());

    await master.deleteItem((master.state as MasterViewLoaded).items.single);
    expect(
      await db.getOptional('SELECT id FROM items WHERE id = ?', [created.id]),
      isNull,
    );
    final queued = await db.get(
      'SELECT state FROM attachments_queue WHERE id = ?',
      [created.id],
    );
    // ignore: experimental_member_use
    expect(queued['state'], AttachmentState.queuedDelete.index);
  });

  testWidgets(
    'a new group keeps its preset after cancellation and saves a gallery crop',
    (tester) async {
      const picker = MethodChannel('plugins.flutter.io/image_picker');
      const cropper = MethodChannel('plugins.hunghd.vn/image_cropper');
      final messenger = tester.binding.defaultBinaryMessenger;
      final original = File('images/image_1.jpg').absolute;
      final cropped = File('images/image_2.jpg').absolute;
      final requestedSources = <int>[];
      messenger.setMockMethodCallHandler(picker, (call) async {
        final source = call.arguments['source'] as int;
        requestedSources.add(source);
        return source == ImageSource.gallery.index ? original.path : null;
      });
      messenger.setMockMethodCallHandler(cropper, (call) async {
        expect(call.arguments['source_path'], original.path);
        return cropped.path;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(picker, null);
        messenger.setMockMethodCallHandler(cropper, null);
      });
      final master = await tester.runAsync(() async {
        final cubit = MasterViewCubit(prefs);
        addTearDown(cubit.close);
        await cubit.stream.firstWhere((state) => state is MasterViewLoaded);
        return cubit;
      });
      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider.value(value: master!, child: MasterView()),
        ),
      );
      master.showItemDialog();
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, title),
        'Gallery group',
      );
      await tester.enterText(
        find.widgetWithText(TextField, '${member}1'),
        'Alex',
      );
      await tester.enterText(
        find.widgetWithText(TextField, '${member}2'),
        'Sam',
      );
      await tester.tap(find.byIcon(Icons.camera_alt));
      await tester.pumpAndSettle();
      final imagePickerState = master.state as MasterViewItemDialogImagePicker;
      await tester.tap(find.byIcon(Icons.camera_alt).hitTestable().last);
      await tester.pumpAndSettle();
      expect(
        (master.state as MasterViewItemDialogImagePicker).image,
        imagePickerState.image,
      );
      expect(
        (master.state as MasterViewItemDialogImagePicker).imageFile,
        isNull,
      );

      final galleryButton = find
          .ancestor(
            of: find.byIcon(Icons.image).hitTestable(),
            matching: find.byWidgetPredicate(
              (widget) => widget is GestureDetector && widget.onTap != null,
            ),
          )
          .first;
      await tester.runAsync(() async {
        final selected = master.stream.firstWhere(
          (state) =>
              state is MasterViewItemDialogImagePicker &&
              state.imageFile != null,
        );
        tester.widget<GestureDetector>(galleryButton).onTap!();
        await selected.timeout(const Duration(seconds: 5));
      });
      await tester.pumpAndSettle();
      expect(requestedSources, [
        ImageSource.camera.index,
        ImageSource.gallery.index,
      ]);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.decoration is BoxDecoration &&
              (widget.decoration as BoxDecoration).image?.image is MemoryImage,
        ),
        findsOneWidget,
      );
      await tester.tap(find.text(dialogOk).hitTestable().last);
      await tester.pumpAndSettle();
      final createGroup = tester.widget<CustomDialog>(
        find.byType(CustomDialog).last,
      );
      await tester.runAsync(() async => await createGroup.onConfirmed!());
      await waitForWidget(tester, find.text('Gallery group'));
      final saved = await tester.runAsync(
        () => store.getItem((master.state as MasterViewLoaded).items.single.id),
      );
      expect(saved?.image, await tester.runAsync(cropped.readAsBytes));
    },
  );

  testWidgets(
    'creates a group, opens it and shows its edited title on return',
    (tester) async {
      final master = await tester.runAsync(() async {
        final master = MasterViewCubit(prefs);
        addTearDown(master.close);
        await master.stream.firstWhere((state) => state is MasterViewLoaded);
        return master;
      });
      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider.value(value: master!, child: MasterView()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.add).hitTestable());
      await tester.pumpAndSettle();
      expect(find.byType(ItemDialog), findsOneWidget);
      final originalColors = List<Color>.of(colormap);
      addTearDown(() => colormap.setAll(0, originalColors));
      await tester.tap(find.byIcon(Icons.color_lens).first);
      await tester.pumpAndSettle();
      tester
          .widget<BlockPicker>(find.byType(BlockPicker))
          .onColorChanged(originalColors[4]);
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, title), 'Weekend');
      await tester.enterText(
        find.widgetWithText(TextField, '${member}1'),
        'Alex',
      );
      await tester.enterText(
        find.widgetWithText(TextField, '${member}2'),
        'Sam',
      );
      await tester.tap(find.byIcon(Icons.camera_alt));
      await tester.pumpAndSettle();
      final preset = find.byWidgetPredicate(
        (widget) =>
            widget is Image &&
            widget.image is AssetImage &&
            (widget.image as AssetImage).assetName == 'images/image_2.jpg',
      );
      await tester.ensureVisible(preset);
      await tester.tap(preset);
      await tester.tap(find.text(dialogOk).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text(dialogOk));
      final groupRow = find.descendant(
        of: find.byType(ItemTile),
        matching: find.text('Weekend'),
      );
      await waitForWidget(tester, groupRow.hitTestable());

      await tester.tap(groupRow.hitTestable());
      await waitForWidget(tester, find.text('Alex').hitTestable());
      expect(find.byType(DetailView), findsOneWidget);
      expect(find.text('Sam'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.edit));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Weekend trip');
      await tester.tap(find.byIcon(Icons.done));
      await waitForWidget(
        tester,
        find
            .descendant(
              of: find.byType(AppBar),
              matching: find.byWidgetPredicate(
                (widget) => widget is Text && widget.data == 'Weekend trip',
              ),
            )
            .hitTestable(),
      );
      await tester.pageBack();
      await waitForWidget(tester, find.text('Weekend trip').hitTestable());
      expect(find.byType(MasterView), findsOneWidget);
      expect(find.text('Weekend'), findsNothing);
      final rows = await tester.runAsync(
        () => db.getAll('SELECT name FROM items'),
      );
      expect(rows!.single['name'], 'Weekend trip');
      final saved = await tester.runAsync(() async {
        final row = await db.get('SELECT id FROM items');
        return store.getItem(row['id'] as String);
      });
      final presetImage = await rootBundle.load('images/image_2.jpg');
      expect(saved!.image, Uint8List.sublistView(presetImage));
      expect(
        saved.members.firstWhere((member) => member.name == 'Alex').color,
        originalColors[4].toARGB32(),
      );
    },
  );

  testWidgets('edits an expense from its tile and reloads the updated split', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(440, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final detail = await prepareDetail(tester);
    await tester.runAsync(() async {
      await store.insertMember(
        Member(
          id: 'taylor',
          itemId: 'trip',
          name: 'Taylor',
          color: Colors.green.toARGB32(),
        ),
      );
      final expense = Transaction(
        id: 'meal',
        description: 'Dinner',
        itemId: 'trip',
        memberId: 'alex',
        date: DateTime.now(),
        value: 30,
        operations: [
          Operation(
            id: 'payment',
            itemId: 'trip',
            transactionId: 'meal',
            memberId: 'alex',
            value: 30,
          ),
          Operation(
            id: 'alex-share',
            itemId: 'trip',
            transactionId: 'meal',
            memberId: 'alex',
            value: -15,
          ),
          Operation(
            id: 'sam-share',
            itemId: 'trip',
            transactionId: 'meal',
            memberId: 'sam',
            value: -15,
          ),
        ],
      );
      await store.insertTransaction(expense);
      await detail.fetchData();
    });
    await showDetail(tester, detail);
    await tester.tap(find.text('Dinner'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(TransactionTile),
        matching: find.byIcon(Icons.edit),
      ),
    );
    await tester.pumpAndSettle();

    final dialog = find.byType(TransactionDialog);
    final fields = find.descendant(
      of: dialog,
      matching: find.byType(TextField),
    );
    await tester.enterText(fields.first, 'Dinner and drinks');
    await tester.enterText(fields.at(1), '4000');
    await tester.tap(
      find.descendant(of: find.byType(PayerBar), matching: find.text('Sam')),
    );
    await tester.tap(find.byIcon(Icons.unfold_more));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    final participants = find.byType(MemberBar);
    await tester.tap(
      find.descendant(of: participants, matching: find.text('Alex')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: participants, matching: find.text('Taylor')),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(dialogOk));
    await tester.tap(find.text(dialogOk));
    await waitForWidget(
      tester,
      find
          .descendant(
            of: find.byType(TransactionTile),
            matching: find.text('Dinner and drinks'),
          )
          .hitTestable(),
    );
    expect(find.text('40.00€'), findsOneWidget);
    expect(detail.state.item.members.map((member) => member.balance), [
      0,
      20,
      -20,
    ]);
    final saved = await tester.runAsync(() => store.getItem('trip'));
    final edited = saved!.history.single;
    expect(edited.memberId, 'sam');
    expect(edited.value, 40);
    expect(
      edited.operations.map((entry) => entry.id),
      containsAll(['payment', 'sam-share']),
    );
    expect(
      edited.operations.map((entry) => entry.id),
      isNot(contains('alex-share')),
    );
    expect(edited.operations.map((entry) => entry.memberId), [
      'sam',
      'sam',
      'taylor',
    ]);
  });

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

  testWidgets('Android guest invitation offers sign-in without guest access', (
    tester,
  ) async {
    await prefs.setBool('offline', false);
    const channel = MethodChannel('com.llfbandit.app_links/messages');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'getInitialLink'
          ? 'https://splizz.tiedl.rocks/?invite=12345678-1234-1234-1234-123456789abc&guest=1'
          : null,
    );
    await tester.pumpWidget(MyApp(sharedPreferences: prefs));
    await waitForWidget(tester, find.text('Join a Splizz group'));
    expect(find.byType(TextFormField).hitTestable(), findsNWidgets(2));
    expect(find.text('Join as guest'), findsNothing);
    expect(find.text(continueWithoutAccount), findsNothing);
    expect(prefs.getBool('offline'), isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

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

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:powersync/powersync.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:splizz/data/app_config.dart';
import 'package:splizz/data/backend_connector.dart';
import 'package:splizz/data/database.dart';
import 'package:splizz/models/item.model.dart';
import 'package:splizz/models/member.model.dart';
import 'package:splizz/models/operation.model.dart';
import 'package:splizz/models/schema.dart';
import 'package:splizz/models/transaction.model.dart';
import 'package:splizz/models/user.model.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide User;

const _syncTimeout = Duration(seconds: 90);

void _enableHostServices() {
  // The host binding stubs HTTP and has no native preferences plugin.
  final previousOverrides = HttpOverrides.current;
  HttpOverrides.global = null;
  addTearDown(() => HttpOverrides.global = previousOverrides);
  // This opt-in test lives outside test/ so the regular suite stays offline.
  // ignore: invalid_use_of_visible_for_testing_member
  SharedPreferences.setMockInitialValues({});
}

Future<Supabase> _initializeSupabase(
  Uri server,
  String key,
  http.Client client,
) {
  return Supabase.initialize(
    url: server.toString(),
    publishableKey: key,
    httpClient: client,
    debug: false,
    authOptions: const FlutterAuthClientOptions(
      detectSessionInUri: false,
      localStorage: EmptyLocalStorage(),
    ),
  );
}

class _TemporaryPaths extends PathProviderPlatform {
  _TemporaryPaths(this.directory);

  final Directory directory;

  @override
  Future<String?> getApplicationSupportPath() async => directory.path;

  @override
  Future<String?> getApplicationDocumentsPath() async => directory.path;
}

/// Fail the first fixture expense upload before it reaches Supabase, then
/// lose the first successful response from Supabase to the same insert.
class _InterruptExpenseUpload extends http.BaseClient {
  _InterruptExpenseUpload(this.server, this.expenseId);

  final Uri server;
  final String expenseId;
  final _client = http.Client();
  int attempts = 0;
  final expenseResponses = <int>[];
  bool lostSuccessfulResponse = false;
  Future<void> Function()? afterExpenseUpdate;
  final expenseEditIds = <String>[];
  final uploadResponses = <String, int>{};
  String? discardedCode;
  String? duplicateConstraint;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    var isFixtureExpense = false;
    if (request is http.Request &&
        request.method == 'POST' &&
        request.url.origin == server.origin &&
        request.url.path == '/rest/v1/transactions') {
      final body = jsonDecode(request.body);
      isFixtureExpense = body is Map && body['id'] == expenseId;
      if (isFixtureExpense && ++attempts == 1) {
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(
              jsonEncode({
                'code': '57P01',
                'message': 'Injected transient failure for the fixture expense',
              }),
            ),
          ),
          500,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }
    }
    final response = await _client
        .send(request)
        .timeout(const Duration(seconds: 20));
    if (request.method == 'POST' &&
        request.url.origin == server.origin &&
        request.url.path.startsWith('/rest/v1/')) {
      uploadResponses[request.url.pathSegments.last] = response.statusCode;
    }
    if (isFixtureExpense) {
      expenseResponses.add(response.statusCode);
      if (!lostSuccessfulResponse &&
          response.statusCode >= 200 &&
          response.statusCode < 300) {
        await response.stream.drain<void>().timeout(
          const Duration(seconds: 20),
        );
        lostSuccessfulResponse = true;
        throw http.ClientException(
          'Lost the response to the committed fixture insert',
        );
      }
    }
    if (request is http.Request &&
        request.method == 'POST' &&
        request.url.origin == server.origin &&
        request.url.path == '/rest/v1/rpc/save_expense_edit' &&
        response.statusCode >= 200 &&
        response.statusCode < 300) {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      if (body['expense']['id'] == expenseId) {
        expenseEditIds.add(body['edit_id'] as String);
        if (afterExpenseUpdate case final afterUpdate?) {
          afterExpenseUpdate = null;
          await response.stream.drain<void>().timeout(
            const Duration(seconds: 20),
          );
          await afterUpdate();
        }
      }
    }
    return response;
  }

  @override
  void close() => _client.close();
}

String _requiredEnvironment(String name) {
  final value = Platform.environment[name];
  if (value == null || value.isEmpty) throw StateError('Missing $name');
  return value;
}

Uri _debugEndpoint(String debugKey, String releaseKey) {
  final debug = Uri.parse(dotenv.get(debugKey));
  final release = Uri.tryParse(dotenv.maybeGet(releaseKey) ?? '');
  if (debug.scheme != 'https' ||
      debug.host.isEmpty ||
      debug.userInfo.isNotEmpty ||
      debug.hasQuery ||
      debug.hasFragment) {
    throw StateError('$debugKey must be an HTTPS service URL');
  }
  if (release != null &&
      release.hasAuthority &&
      debug.origin == release.origin) {
    throw StateError('$debugKey points to the same service as $releaseKey');
  }
  return debug;
}

Future<T> _until<T>(String description, Future<T?> Function() probe) async {
  final timer = Stopwatch()..start();
  while (timer.elapsed < _syncTimeout) {
    final result = await probe().timeout(_syncTimeout - timer.elapsed);
    if (result != null) return result;
    await Future<void>.delayed(const Duration(milliseconds: 350));
  }
  throw TimeoutException('Timed out waiting for $description', _syncTimeout);
}

Future<void> _tryRestrictedWrite(Future<void> Function() write) async {
  try {
    await write().timeout(const Duration(seconds: 20));
  } on PostgrestException catch (error) {
    // RLS rejects inserts with 42501 and can silently filter UPDATE/DELETE.
    // The test checks the actual dev-server rows after every attempt.
    if (error.code != '42501') rethrow;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'host harness initializes Supabase and makes real HTTP requests',
    () async {
      _enableHostServices();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        request.response.headers.contentType = ContentType.json;
        request.response.write('[{"id":"reachable"}]');
        await request.response.close();
      });

      final address = Uri(scheme: 'http', host: '127.0.0.1', port: server.port);
      final transport = _InterruptExpenseUpload(address, 'fixture');
      addTearDown(transport.close);
      final supabase = await _initializeSupabase(
        address,
        'loopback-test-key',
        transport,
      );
      addTearDown(supabase.dispose);

      final rows = await supabase.client.from('items').select('id');
      expect(rows.single['id'], 'reachable');
    },
  );

  test('offline migration retries and Supabase enforces group member permissions', () async {
    if (Platform.environment['SPLIZZ_RUN_STAGING_TEST'] != '1' ||
        !AppConfig.isDebug) {
      throw StateError(
        'Use bash tool/test_staging.sh to run against the debug backend',
      );
    }
    final ownerEmail = _requiredEnvironment('SPLIZZ_STAGING_OWNER_EMAIL');
    final ownerPassword = _requiredEnvironment('SPLIZZ_STAGING_OWNER_PASSWORD');
    final readerEmail = _requiredEnvironment('SPLIZZ_STAGING_READER_EMAIL');
    final readerPassword = _requiredEnvironment(
      'SPLIZZ_STAGING_READER_PASSWORD',
    );
    expect(
      readerEmail.toLowerCase(),
      isNot(ownerEmail.toLowerCase()),
      reason: 'Use two distinct dev accounts',
    );

    await dotenv.load(fileName: 'keys.env');
    final server = _debugEndpoint('DEBUG_SUPABASE_URL', 'SUPABASE_URL');
    _debugEndpoint('POWERSYNC_DEBUG_URL', 'POWERSYNC_URL');
    final key = dotenv.get('DEBUG_SUPABASE_ANON_KEY');
    _enableHostServices();

    final directory = await Directory.systemTemp.createTemp('splizz-staging-');
    final oldPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TemporaryPaths(directory);
    addTearDown(() async {
      PathProviderPlatform.instance = oldPaths;
      await directory.delete(recursive: true);
    });

    final item = Item(
      name: 'Staging sync fixture ${DateTime.now().toUtc().toIso8601String()}',
    );
    final ownerMember = Member(
      name: 'Fixture owner',
      color: 0xfffbc02d,
      itemId: item.id,
      email: 'thisIsMe',
    );
    final readerMember = Member(
      name: 'Fixture reader',
      color: 0xff1976d2,
      itemId: item.id,
      email: readerEmail,
    );
    final expense = Transaction(
      itemId: item.id,
      memberId: ownerMember.id,
      description: 'Offline fixture expense',
      date: DateTime.now(),
      value: 30,
    );
    expense.operations = [
      for (final (member, amount) in [
        (ownerMember, 30.0),
        (readerMember, -30.0),
      ])
        Operation(
          itemId: item.id,
          transactionId: expense.id,
          memberId: member.id,
          value: amount,
        ),
    ];

    final transport = _InterruptExpenseUpload(server, expense.id);
    addTearDown(transport.close);
    final uploadLogs = Logger('powersync-supabase').onRecord.listen((record) {
      final error = record.error;
      if (error is PostgrestException) {
        transport.discardedCode = error.code;
        if (error.code == '23505') {
          transport.duplicateConstraint = RegExp(
            r'unique constraint "([a-zA-Z0-9_]+)"',
          ).firstMatch(error.message)?.group(1);
        }
      }
    });
    addTearDown(uploadLogs.cancel);
    final supabase = await _initializeSupabase(server, key, transport);
    addTearDown(supabase.dispose);
    final owner = supabase.client;
    final store = DatabaseHelper.instance;
    final ownerDb = await store.database;
    addTearDown(ownerDb.close);
    String? invitationId;
    addTearDown(() async {
      await store.attachmentQueue.stopSyncing();
      await ownerDb.disconnect();
      if (owner.auth.currentUser == null) return;
      // Keep the owner's grant until the item is removed. Scope every delete
      // to the UUID created by this run, even when a permission check fails.
      for (final table in ['operations', 'transactions', 'members']) {
        await owner
            .from(table)
            .delete()
            .eq('item_id', item.id)
            .timeout(const Duration(seconds: 20));
      }
      if (invitationId case final id?) {
        await owner
            .from('shared')
            .delete()
            .eq('id', id)
            .timeout(const Duration(seconds: 20));
      }
      await owner
          .from('items')
          .delete()
          .eq('id', item.id)
          .timeout(const Duration(seconds: 20));
      final remaining = await owner
          .from('items')
          .select('id')
          .eq('id', item.id)
          .maybeSingle();
      expect(
        remaining,
        isNull,
        reason: 'Could not clean up staging item ${item.id}',
      );
      await owner
          .from('shared')
          .delete()
          .eq('item_id', item.id)
          .timeout(const Duration(seconds: 20));
    });

    await ownerDb.execute(
      'INSERT INTO items (name, image, timestamp, id) VALUES (?, ?, ?, ?)',
      item.toMap().values.toList(),
    );
    await store.insertMember(ownerMember);
    await store.insertMember(readerMember);
    await store.insertTransaction(expense);
    expect((await store.getItem(item.id)).history.single.value, 30);
    expect(await ownerDb.getNextCrudTransaction(), isNull);

    final reader = SupabaseClient(server.toString(), key);
    addTearDown(reader.dispose);
    await reader.auth.signInWithPassword(
      email: readerEmail,
      password: readerPassword,
    );
    final readerAccount = reader.auth.currentUser!;
    await owner.auth.signInWithPassword(
      email: ownerEmail,
      password: ownerPassword,
    );
    expect(readerAccount.id, isNot(owner.auth.currentUser!.id));
    await store.login().timeout(_syncTimeout);
    Future<Map<String, dynamic>?> remoteExpense() => owner
        .from('transactions')
        .select('id, description, value')
        .eq('id', expense.id)
        .maybeSingle();

    final migrated = await _until('the offline expense to reach Supabase', () {
      expect(
        transport.discardedCode,
        isNull,
        reason:
            'PowerSync discarded the migration upload. '
            'Supabase POST statuses by table: ${transport.uploadResponses}. '
            'Fixture expense attempts: ${transport.attempts}. '
            'Duplicate constraint: ${transport.duplicateConstraint}.',
      );
      return remoteExpense();
    });
    expect(migrated['value'], 30);
    final migratedOperations = await _until(
      'the replayed upload to drain',
      () async {
        expect(transport.discardedCode, isNull);
        if ((await ownerDb.getUploadQueueStats()).count != 0) return null;
        return owner
            .from('operations')
            .select('id, member_id, value')
            .eq('transaction_id', expense.id)
            .eq('item_id', item.id);
      },
    );
    expect(transport.lostSuccessfulResponse, isTrue);
    expect(
      transport.expenseResponses,
      [201, 409],
      reason:
          'Supabase must commit the first real insert and reject its replay',
    );
    expect(transport.attempts, 3);
    final migratedExpenses = await owner
        .from('transactions')
        .select('id, value')
        .eq('item_id', item.id);
    expect(migratedExpenses, [
      {'id': expense.id, 'value': 30},
    ]);
    expect(
      migratedOperations,
      unorderedEquals([
        for (final operation in expense.operations)
          {
            'id': operation.id,
            'member_id': operation.memberId,
            'value': operation.value,
          },
      ]),
    );
    await expectLater(
      reader.rpc<void>(
        'save_expense_edit',
        params: {
          'edit_id': expense.id,
          'expense': expense.toMap(),
          'splits': expense.operations.map((row) => row.toMap()).toList(),
        },
      ),
      throwsA(
        isA<PostgrestException>().having(
          (error) => error.code,
          'code',
          '42501',
        ),
      ),
      reason: 'The atomic edit migration must be applied and reject nonmembers',
    );
    final local = await store.getItem(item.id);
    expect(
      local.members.firstWhere((member) => member.id == ownerMember.id).email,
      owner.auth.currentUser!.email,
    );
    expect(
      local.members.map((member) => member.balance),
      unorderedEquals([30, -30]),
    );
    expect(await store.canEditItem(item.id), isTrue);
    expect(
      await ownerDb.getAll('SELECT id FROM inactive_local_items WHERE id = ?', [
        item.id,
      ]),
      isEmpty,
    );

    final outsiderExpense = Transaction(
      itemId: item.id,
      memberId: readerMember.id,
      description: 'Non-member write fixture',
      date: DateTime.now(),
      value: 1,
    );
    await _tryRestrictedWrite(() async {
      await reader.from('transactions').insert(outsiderExpense.toMap());
    });
    expect(
      await owner
          .from('transactions')
          .select('id')
          .eq('id', outsiderExpense.id)
          .maybeSingle(),
      isNull,
      reason: 'Adding expenses requires a grant for this group',
    );
    await _tryRestrictedWrite(() async {
      await reader
          .from('transactions')
          .update({'value': 1})
          .eq('id', expense.id);
    });
    expect((await remoteExpense())?['value'], 30);

    final invitation = User(
      itemId: item.id,
      userEmail: readerAccount.email!,
      fullAccess: false,
      expirationDate: DateTime.now().toUtc().add(const Duration(minutes: 15)),
    );
    invitationId = invitation.id;
    final grant = await store.addPermission(invitation);
    expect(grant.isSuccess, isTrue, reason: grant.message);
    await _until(
      'the invitation to reach Supabase',
      () => owner
          .from('shared')
          .select('id')
          .eq('id', invitation.id)
          .maybeSingle(),
    );

    // Claim with the reader's authenticated role, as the app's invitation flow does.
    await reader
        .from('shared')
        .update({'user_id': readerAccount.id, 'expiration_date': null})
        .eq('id', invitation.id);
    await _until('the read-only invitation to be claimed', () async {
      final grant = await owner
          .from('shared')
          .select('user_id, full_access')
          .eq('id', invitation.id)
          .maybeSingle();
      if (grant?['user_id'] != readerAccount.id) return null;
      expect(
        grant?['full_access'],
        anyOf(isFalse, equals(0)),
        reason: 'Claiming the invitation must preserve limited group access',
      );
      return grant;
    });

    final readerDb = PowerSyncDatabase(
      schema: schema,
      path: '${directory.path}/reader.db',
    );
    addTearDown(readerDb.close);
    await readerDb.initialize();
    final readerConnector = BackendConnector(client: reader);
    await readerDb.connect(connector: readerConnector);
    Future<Map<String, dynamic>?> syncedReaderExpense() => readerDb.getOptional(
      'SELECT value, description FROM transactions WHERE id = ?',
      [expense.id],
    );

    expect(
      (await _until(
        'the reader to receive the expense',
        syncedReaderExpense,
      ))['value'],
      30,
    );
    final thirdMember = Member(
      name: 'Third split member',
      color: 0xff388e3c,
      itemId: item.id,
    );
    await store.insertMember(thirdMember);
    await _until(
      'the reader to receive the third split member',
      () => readerDb.getOptional('SELECT id FROM members WHERE id = ?', [
        thirdMember.id,
      ]),
    );
    final payment = expense.operations.singleWhere(
      (operation) => operation.memberId == ownerMember.id,
    );
    final originalShare = expense.operations.singleWhere(
      (operation) => operation.memberId == readerMember.id,
    );
    Operation thirdMemberShare(double value) => Operation(
      itemId: item.id,
      transactionId: expense.id,
      memberId: thirdMember.id,
      value: value,
    );
    final ownerEdit = Transaction.copy(expense)
      ..description = 'Offline owner edit'
      ..value = 41
      ..operations = [
        Operation.copy(payment)..value = 41,
        thirdMemberShare(-41),
      ];
    final readerEdit = Transaction.copy(expense)
      ..description = 'Offline member edit'
      ..value = 53
      ..operations = [
        Operation.copy(payment)..value = 53,
        Operation.copy(originalShare)..value = -33,
        thirdMemberShare(-20),
      ];
    await Future.wait([ownerDb.disconnect(), readerDb.disconnect()]);
    await Future.wait([
      store.saveEditedTransaction(ownerEdit, db: ownerDb),
      store.saveEditedTransaction(readerEdit, db: readerDb),
    ]);
    expect(
      (await syncedReaderExpense())?['description'],
      readerEdit.description,
    );
    expect((await remoteExpense())?['description'], expense.description);
    expect((await ownerDb.getUploadQueueStats()).count, greaterThan(0));
    expect((await readerDb.getUploadQueueStats()).count, greaterThan(0));

    final interleave =
        Platform.environment['SPLIZZ_TEST_INTERLEAVED_SPLITS'] == '1';
    final ownerUpdated = Completer<void>();
    final releaseOwner = Completer<void>();
    if (interleave) {
      // Let the member commit after the owner, but before the owner gets
      // a response. Replaying the older edit must leave the member's edit intact.
      transport.afterExpenseUpdate = () async {
        ownerUpdated.complete();
        await releaseOwner.future;
        throw http.ClientException(
          'Lost the response to the committed owner edit',
        );
      };
    }
    try {
      await store.connectToDatabase(ownerDb);
      if (interleave) {
        await ownerUpdated.future.timeout(_syncTimeout);
      } else {
        await _until(
          'the owner edit to upload',
          () async =>
              (await ownerDb.getUploadQueueStats()).count == 0 ? true : null,
        );
      }
      final ownerSplits = await owner
          .from('operations')
          .select('id')
          .eq('transaction_id', expense.id);
      expect(
        ownerSplits.map((row) => row['id']),
        unorderedEquals(ownerEdit.operations.map((operation) => operation.id)),
        reason: 'The first edit must remove the original share and add its replacement',
      );
      await readerDb.connect(connector: readerConnector);
      await _until(
        'the member edit to upload',
        () async =>
            (await readerDb.getUploadQueueStats()).count == 0 ? true : null,
      );
    } finally {
      releaseOwner.complete();
    }
    await _until(
      'both edit queues to drain',
      () async =>
          (await ownerDb.getUploadQueueStats()).count == 0 ? true : null,
    );

    if (interleave) {
      expect(transport.expenseEditIds, hasLength(2));
      expect(transport.expenseEditIds.toSet(), hasLength(1));
    }
    final remote = (await remoteExpense())!;
    expect(remote['description'], readerEdit.description);
    final remoteSplits = await owner
        .from('operations')
        .select('id, member_id, value')
        .eq('transaction_id', expense.id);
    List<Map<String, dynamic>> splitRows(Iterable<Operation> operations) => [
      for (final operation in operations)
        {
          'id': operation.id,
          'member_id': operation.memberId,
          'value': operation.value,
        },
    ];
    final matchingSplits = unorderedEquals(splitRows(readerEdit.operations));
    expect(remote['value'], readerEdit.value);
    expect(
      remoteSplits,
      matchingSplits,
      reason: 'The server must retain one complete edit, including its matching splits',
    );
    for (final db in [ownerDb, readerDb]) {
      await _until(
        'the complete expense edit to sync to both clients',
        () async {
          final row = await db.getOptional(
            'SELECT description, value FROM transactions WHERE id = ?',
            [expense.id],
          );
          final splits = await store.getTransactionOperations(
            expense.id,
            db: db,
          );
          return row?['description'] == readerEdit.description &&
                  row?['value'] == readerEdit.value &&
                  matchingSplits.matches(splitRows(splits), {})
              ? true
              : null;
        },
      );
    }

    await store.saveEditedTransaction(
      Transaction.copy(expense)..description = 'Edited by owner',
    );
    await _until('the owner edit to sync to the reader', () async {
      final entry = await syncedReaderExpense();
      return entry?['description'] == 'Edited by owner' ? entry : null;
    });

    await reader
        .from('transactions')
        .update({'description': 'Edited by group member'})
        .eq('id', expense.id);
    expect((await remoteExpense())?['description'], 'Edited by group member');

    final memberExpense = Transaction(
      itemId: item.id,
      memberId: readerMember.id,
      description: 'Added by group member',
      date: DateTime.now(),
      value: 12,
    );
    await reader.from('transactions').insert(memberExpense.toMap());

    final split = Operation(
      itemId: item.id,
      transactionId: memberExpense.id,
      memberId: readerMember.id,
      value: 12,
    );
    await reader.from('operations').insert(split.toMap());
    await reader.from('operations').update({'value': 15}).eq('id', split.id);
    expect(
      (await owner
          .from('operations')
          .select('value')
          .eq('id', split.id)
          .single())['value'],
      15,
    );
    await reader.from('operations').delete().eq('id', split.id);
    expect(
      await owner
          .from('operations')
          .select('id')
          .eq('id', split.id)
          .maybeSingle(),
      isNull,
    );
    expect(
      await owner
          .from('transactions')
          .select('id')
          .eq('id', memberExpense.id)
          .maybeSingle(),
      isNotNull,
    );

    await _tryRestrictedWrite(() async {
      await reader.from('transactions').delete().eq('id', expense.id);
    });
    expect((await remoteExpense())?['description'], 'Edited by group member');

    final privateItem = Item(name: '${item.name} (unshared)');
    final privateMember = Member(
      itemId: privateItem.id,
      name: 'Private fixture owner',
      color: ownerMember.color,
    );
    final privateExpense = Transaction(
      itemId: privateItem.id,
      memberId: privateMember.id,
      description: 'Unshared expense',
      value: 8,
      date: DateTime.now(),
    );
    addTearDown(() async {
      await owner.from('transactions').delete().eq('id', privateExpense.id);
      await owner.from('members').delete().eq('id', privateMember.id);
      await owner.from('items').delete().eq('id', privateItem.id);
      await owner.from('shared').delete().eq('item_id', privateItem.id);
    });
    await owner.from('items').insert(privateItem.toMap());
    await owner
        .from('shared')
        .insert(
          User(
            itemId: privateItem.id,
            userId: owner.auth.currentUser!.id,
            userEmail: owner.auth.currentUser!.email,
            fullAccess: true,
          ).toMap(),
        );
    await owner.from('members').insert(privateMember.toMap());
    await owner.from('transactions').insert(privateExpense.toMap());

    final visibleGroups = await reader.from('items').select('id').inFilter(
      'id',
      [item.id, privateItem.id],
    );
    expect(visibleGroups.map((row) => row['id']), [item.id]);
    final visibleExpenses = await reader
        .from('transactions')
        .select('id')
        .inFilter('id', [expense.id, privateExpense.id]);
    expect(visibleExpenses.map((row) => row['id']), [expense.id]);
    await owner.from('shared').delete().eq('id', invitation.id);
    expect(
      await reader
          .from('transactions')
          .select('id')
          .eq('id', expense.id)
          .maybeSingle(),
      isNull,
      reason: 'Revocation must remove server-side read access',
    );
    await _tryRestrictedWrite(() async {
      await reader
          .from('transactions')
          .update({'value': 777})
          .eq('id', expense.id);
    });
    expect((await remoteExpense())?['value'], 30);
    await _until('PowerSync to remove the revoked group expense', () async {
      return await syncedReaderExpense() == null ? true : null;
    });
    expect(
      await readerDb.getOptional('SELECT id FROM items WHERE id = ?', [
        privateItem.id,
      ]),
      isNull,
    );
    expect(
      await readerDb.getOptional('SELECT id FROM transactions WHERE id = ?', [
        privateExpense.id,
      ]),
      isNull,
    );

    final reusable = await store.addPermission(User(itemId: item.id));
    expect(reusable.isSuccess, isTrue, reason: reusable.message);
    final reusableId = (reusable.value as User).id;
    Future<String> claimReusableLink() => reader.rpc<String>(
      'claim_reusable_item_invitation',
      params: {'invitation_id': reusableId},
    );

    expect(await claimReusableLink(), 'joined');
    expect(await claimReusableLink(), 'already_joined');
    final renewedGrant = await owner
        .from('shared')
        .select('id, full_access')
        .eq('item_id', item.id)
        .eq('user_id', readerAccount.id)
        .single();
    expect(renewedGrant['full_access'], anyOf(isFalse, equals(0)));
    await _until(
      'PowerSync to restore the rejoined expense',
      syncedReaderExpense,
    );
    await owner.from('shared').delete().eq('id', renewedGrant['id']);
  }, timeout: const Timeout(Duration(minutes: 9)));
}

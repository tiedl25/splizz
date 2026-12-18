import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:powersync/attachments/attachments.dart';
import 'package:powersync/powersync.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:splizz/data/backend_connector.dart';
import 'package:splizz/data/database.dart';
import 'package:splizz/data/storage_adapter.dart';
import 'package:splizz/models/operation.model.dart';
import 'package:splizz/models/schema.dart';
import 'package:splizz/models/transaction.model.dart';
import 'package:splizz/models/user.model.dart';
import 'package:splizz/resources/strings.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide User;

import 'support/auth_session.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final requests = <http.Request>[];
  late MockClient client;
  late PowerSyncDatabase db;
  late BackendConnector connector;
  String? rejection;
  String? rejectionPath;
  final remoteItems = <String>{};
  var rejectDuplicateInserts = false;
  Completer<http.Response>? refreshResponse;
  var reusableClaimStatus = 'unavailable';
  String? reusableRpcError;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    client = MockClient((request) async {
      requests.add(request);
      if (request.url.path == '/auth/v1/token' &&
          request.url.queryParameters['grant_type'] == 'refresh_token' &&
          refreshResponse != null) {
        return refreshResponse!.future;
      }
      if (request.url.path.startsWith('/rest/v1/rpc/') &&
          reusableRpcError != null) {
        if (reusableRpcError == 'network') {
          throw http.ClientException('Simulated network failure');
        }
        return http.Response(
          jsonEncode({
            'code': reusableRpcError,
            'message': 'Simulated RPC failure',
          }),
          403,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path == '/rest/v1/rpc/claim_reusable_item_invitation') {
        return http.Response(
          jsonEncode(reusableClaimStatus),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path.startsWith('/storage/v1/object/')) {
        final response = request.method == 'GET'
            ? http.Response.bytes([1, 2, 3], 200, request: request)
            : http.Response(
                request.method == 'DELETE'
                    ? '[]'
                    : '{"Key":"images/cover.jpg"}',
                200,
                request: request,
                headers: {'content-type': 'application/json'},
              );
        return response;
      }
      var error = rejectionPath == null || request.url.path == rejectionPath
          ? rejection
          : null;
      var message = 'Test rejection';
      if (error == null &&
          rejectDuplicateInserts &&
          request.method == 'POST' &&
          request.url.path == '/rest/v1/items') {
        final id =
            (jsonDecode(request.body) as Map<String, dynamic>)['id'] as String;
        if (!remoteItems.add(id)) {
          error = '23505';
          message =
              'duplicate key value violates unique constraint "items_pkey"';
        }
      }
      return error == null
          ? http.Response('', 204, request: request)
          : http.Response(
              jsonEncode({'code': error, 'message': message}),
              error == '42501' ? 403 : (error == '23505' ? 409 : 500),
              request: request,
              headers: {'content-type': 'application/json'},
            );
    });
    final supabase = await Supabase.initialize(
      url: 'https://splizz.invalid',
      publishableKey: 'offline-test-key',
      httpClient: client,
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
    );
    addTearDown(supabase.dispose);
  });

  setUp(() async {
    refreshResponse = null;
    reusableClaimStatus = 'unavailable';
    reusableRpcError = null;
    requests.clear();
    rejection = null;
    rejectionPath = null;
    remoteItems.clear();
    rejectDuplicateInserts = false;
    connector = BackendConnector();
    final directory = await Directory.systemTemp.createTemp('splizz-sync-');
    addTearDown(() => directory.delete(recursive: true));
    db = PowerSyncDatabase(schema: schema, path: '${directory.path}/sync.db');
    addTearDown(db.close);
    await db.initialize();
  });

  test(
    'signed-out credentials and an empty upload queue make no HTTP requests',
    () async {
      expect(await connector.fetchCredentials(), isNull);
      await connector.uploadData(db);
      expect(requests, isEmpty);
    },
  );

  test(
    'PowerSync awaits a refreshed session before returning credentials',
    () async {
      const endpoint = 'https://sync.splizz.invalid';
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMessageHandler('flutter/assets', (message) async {
        if (const StringCodec().decodeMessage(message) != 'keys.env')
          return null;
        return ByteData.sublistView(
          Uint8List.fromList(
            utf8.encode(
              'POWERSYNC_DEBUG_URL=$endpoint\nPOWERSYNC_URL=$endpoint\n',
            ),
          ),
        );
      });
      addTearDown(() {
        messenger.setMockMessageHandler('flutter/assets', null);
        rootBundle.evict('keys.env');
      });
      await restoreTestSession();
      final session = Supabase.instance.client.auth.currentSession!;
      refreshResponse = Completer<http.Response>();
      connector.invalidateCredentials();
      var finished = false;
      final credentialsFuture = connector.fetchCredentials().then((
        credentials,
      ) {
        finished = true;
        return credentials;
      });
      await Future<void>.delayed(Duration.zero);
      expect(finished, isFalse);
      expect(requests, hasLength(1));

      final body = session.toJson()..['refresh_token'] = 'rotated-test-refresh';
      refreshResponse!.complete(
        http.Response(
          jsonEncode(body),
          200,
          headers: {'content-type': 'application/json'},
        ),
      );
      final credentials = await credentialsFuture;
      expect(credentials?.endpoint, endpoint);
      expect(credentials?.userId, session.user.id);
      expect(credentials?.token, session.accessToken);
      expect(
        credentials?.expiresAt?.millisecondsSinceEpoch,
        session.expiresAt! * 1000,
      );
      expect(
        Supabase.instance.client.auth.currentSession?.refreshToken,
        'rotated-test-refresh',
      );
    },
  );

  test(
    'retries the same expense snapshot before uploading a newer edit',
    () async {
      final store = DatabaseHelper.instance;
      final date = DateTime.utc(2025, 6, 12);
      final expense = Transaction(
        id: 'fare',
        itemId: 'trip',
        memberId: 'alex',
        description: 'Fare',
        value: 10,
        date: date,
        operations: [
          Operation(
            id: 'payment',
            itemId: 'trip',
            memberId: 'alex',
            transactionId: 'fare',
            value: 10,
          ),
        ],
      );
      await store.insertTransaction(expense, db: db);
      for (
        var pending = await db.getNextCrudTransaction();
        pending != null;
        pending = await db.getNextCrudTransaction()
      ) {
        await pending.complete();
      }

      await store.saveEditedTransaction(
        Transaction.copy(expense)
          ..value = 20
          ..operations = [
            Operation.copy(expense.operations.single)..value = 20,
          ],
        db: db,
      );
      await store.saveEditedTransaction(
        Transaction.copy(expense)
          ..value = 30
          ..operations = [
            Operation.copy(expense.operations.single)..value = 30,
          ],
        db: db,
      );

      reusableRpcError = 'network';
      await expectLater(
        connector.uploadData(db),
        throwsA(isA<http.ClientException>()),
      );
      reusableRpcError = null;
      await connector.uploadData(db);
      await connector.uploadData(db);

      expect(
        requests.map((request) => request.url.path),
        everyElement('/rest/v1/rpc/save_expense_edit'),
      );
      final payloads = requests
          .map((request) => jsonDecode(request.body) as Map<String, dynamic>)
          .toList();
      expect(payloads, hasLength(3));
      expect(payloads[0], payloads[1]);
      expect(payloads[0]['edit_id'], isNot(payloads[2]['edit_id']));
      expect(payloads.map((payload) => payload['expense']['value']), [
        20,
        20,
        30,
      ]);
      expect(
        payloads.map((payload) => (payload['splits'] as List).single['value']),
        [20, 20, 30],
      );
      expect(await db.getNextCrudTransaction(), isNull);
    },
  );

  test('uploads queued inserts, updates and deletes in order', () async {
    await db.writeTransaction((tx) async {
      await tx.execute('INSERT INTO items (id, name) VALUES (?, ?)', [
        'trip',
        'Trip',
      ]);
      await tx.execute('UPDATE items SET name = ? WHERE id = ?', [
        'Renamed',
        'trip',
      ]);
      await tx.execute('DELETE FROM items WHERE id = ?', ['trip']);
    });

    await connector.uploadData(db);
    expect(requests.map((request) => request.method), [
      'POST',
      'PATCH',
      'DELETE',
    ]);
    expect(
      requests.map((request) => request.url.path),
      everyElement('/rest/v1/items'),
    );
    expect(jsonDecode(requests.first.body), containsPair('id', 'trip'));
    expect(requests.first.headers['prefer'], isNot(contains('resolution=')));
    expect(jsonDecode(requests[1].body), {'name': 'Renamed'});
    expect(requests[1].url.queryParameters['id'], 'eq.trip');
    expect(requests.last.url.queryParameters['id'], 'eq.trip');
    expect(await db.getNextCrudTransaction(), isNull);
  });

  test('a permanent rejection clears the queued transaction', () async {
    await db.execute('INSERT INTO items (id, name) VALUES (?, ?)', [
      'trip',
      'Trip',
    ]);
    rejection = '42501';

    await connector.uploadData(db);
    expect(requests, hasLength(1));
    expect(await db.getNextCrudTransaction(), isNull);
  });

  test('an unrelated unique violation does not count as a replay', () async {
    await db.writeTransaction((tx) async {
      await tx.execute("INSERT INTO items (id, name) VALUES ('trip', 'Trip')");
      await tx.execute(
        "INSERT INTO members (id, item_id) VALUES ('member', 'trip')",
      );
    });
    rejection = '23505';
    rejectionPath = '/rest/v1/items';

    await connector.uploadData(db);

    expect(requests.map((request) => request.url.path), ['/rest/v1/items']);
    expect(await db.getNextCrudTransaction(), isNull);
  });

  test(
    'a retryable rejection keeps the queued write until a later success',
    () async {
      await db.execute('INSERT INTO items (id, name) VALUES (?, ?)', [
        'trip',
        'Trip',
      ]);
      rejection = '57P01';

      await expectLater(
        connector.uploadData(db),
        throwsA(
          isA<PostgrestException>().having(
            (error) => error.code,
            'code',
            '57P01',
          ),
        ),
      );
      final pending = await db.getNextCrudTransaction();
      expect(pending?.crud.single.id, 'trip');
      rejection = null;

      await connector.uploadData(db);
      expect(requests.map((request) => request.method), ['POST', 'POST']);
      expect(await db.getNextCrudTransaction(), isNull);
    },
  );

  test(
    'signed-out attachment operations fail before contacting storage',
    () async {
      final adapter = SupabaseStorageAdapter();
      // The application adapter uses PowerSync's experimental attachment API.
      // ignore: experimental_member_use
      final attachment = Attachment(
        id: 'attachment',
        filename: 'attachment.jpg',
      );
      final authError = throwsA(
        isA<Exception>().having(
          (error) => error.toString(),
          'message',
          contains('must be logged in'),
        ),
      );
      await expectLater(
        adapter.uploadFile(Stream.value(Uint8List(1)), attachment),
        authError,
      );
      await expectLater(adapter.downloadFile(attachment), authError);
      await expectLater(adapter.deleteFile(attachment), authError);
      expect(requests, isEmpty);
    },
  );

  test('signed-out users cannot create or accept an invitation', () async {
    final store = DatabaseHelper.instance;
    final invitation = User(itemId: 'trip', userEmail: 'sam@example.com');
    expect(
      (await store.addPermission(invitation, db: db)).message,
      notAuthorized,
    );
    expect(
      (await store.confirmPermission(invitation.id, db: db)).message,
      logInForSharing,
    );
    expect(await db.getAll('SELECT * FROM shared'), isEmpty);
  });

  test(
    'reissuing a pending invitation updates its access and expiration',
    () async {
      await restoreTestSession();
      final store = DatabaseHelper.instance;
      final expires = DateTime.utc(2030, 6, 12);
      final invitation = User(
        id: 'original',
        itemId: 'trip',
        userEmail: 'sam@example.com',
        expirationDate: expires,
      );
      expect((await store.addPermission(invitation, db: db)).isSuccess, isTrue);

      final reissue = User(
        id: 'replacement',
        itemId: 'trip',
        userEmail: 'sam@example.com',
        fullAccess: true,
        expirationDate: expires.add(const Duration(days: 1)),
      );
      expect((await store.addPermission(reissue, db: db)).isSuccess, isTrue);
      final saved = User.fromMap(
        (await db.getAll('SELECT * FROM shared')).single,
      );
      expect(saved.id, invitation.id);
      expect(saved.fullAccess, isTrue);
      expect(saved.expirationDate, reissue.expirationDate);

      final selfInvite = User(itemId: 'trip', userEmail: 'alex@example.com');
      expect(
        (await store.addPermission(selfInvite, db: db)).message,
        cannotShareWithYourself,
      );
      expect(requests, isEmpty);
    },
  );

  test(
    'only the invited email can claim access and a claim cannot be repeated',
    () async {
      await restoreTestSession();
      final store = DatabaseHelper.instance;
      final other = User(
        id: 'other',
        itemId: 'other-trip',
        userEmail: 'sam@example.com',
        expirationDate: DateTime.utc(2030),
      );
      final own = User(
        id: 'own',
        itemId: 'trip',
        userEmail: 'alex@example.com',
        expirationDate: DateTime.utc(2030),
        fullAccess: true,
      );
      for (final invite in [other, own]) {
        await db.execute(
          'INSERT INTO shared (item_id, user_id, full_access, user_email, expiration_date, id) VALUES (?, ?, ?, ?, ?, ?)',
          invite.toMap().values.toList(),
        );
      }
      expect(
        (await store.confirmPermission(other.id, db: db)).message,
        notAuthorized,
      );
      expect((await store.confirmPermission(own.id, db: db)).isSuccess, isTrue);

      final permission = await store.getPermission('trip', 'alex', db: db);
      expect(permission.id, own.id);
      expect(permission.fullAccess, isTrue);
      expect(permission.expirationDate, isNull);
      expect(
        (await store.confirmPermission(own.id, db: db)).message,
        itemAlreadyAdded,
      );
      expect(
        (await store.addPermission(own, db: db)).message,
        cannotShareWithYourself,
      );
      expect(requests, isEmpty);
    },
  );

  test(
    'retries a partially uploaded batch without losing its remaining writes',
    () async {
      await db.writeTransaction((tx) async {
        await tx.execute('INSERT INTO items (id, name) VALUES (?, ?)', [
          'trip',
          'Trip',
        ]);
        await tx.execute(
          'INSERT INTO members (id, name, item_id) VALUES (?, ?, ?)',
          ['member', 'Sam', 'trip'],
        );
      });
      rejectDuplicateInserts = true;
      rejectionPath = '/rest/v1/members';
      rejection = '57P01';

      await expectLater(
        connector.uploadData(db),
        throwsA(isA<PostgrestException>()),
      );
      expect(remoteItems, {'trip'});
      expect(await db.getNextCrudTransaction(), isNotNull);

      rejection = null;
      await connector.uploadData(db);
      expect(requests.map((request) => request.url.path), [
        '/rest/v1/items',
        '/rest/v1/members',
        '/rest/v1/items',
        '/rest/v1/members',
      ]);
      expect(remoteItems, {'trip'});
      expect(await db.getNextCrudTransaction(), isNull);
    },
  );

  test(
    'uploads, downloads and removes an attachment for a signed-in user',
    () async {
      await restoreTestSession();
      final adapter = SupabaseStorageAdapter();
      // ignore: experimental_member_use
      final attachment = Attachment(id: 'cover', filename: 'cover.jpg');
      await adapter.uploadFile(
        Stream.fromIterable([
          Uint8List.fromList([1, 2]),
          Uint8List.fromList([3]),
        ]),
        attachment,
      );
      final download = await adapter.downloadFile(attachment);
      expect(await download.expand((chunk) => chunk).toList(), [1, 2, 3]);
      await adapter.deleteFile(attachment);

      expect(requests.map((request) => request.method), [
        'POST',
        'GET',
        'DELETE',
      ]);
      expect(requests.first.url.path, '/storage/v1/object/images/cover.jpg');
      expect(requests.first.headers['x-upsert'], 'true');
      expect(requests[1].url.path, endsWith('/images/cover.jpg'));
      expect(jsonDecode(requests.last.body), {
        'prefixes': ['cover.jpg'],
      });
    },
  );

  test('a reusable invitation is claimed on the server without a local invitation row', () async {
    await restoreTestSession();
    final store = DatabaseHelper.instance;
    reusableClaimStatus = 'joined';
    expect(
      (await store.confirmPermission('link-token', db: db)).isSuccess,
      isTrue,
    );
    reusableClaimStatus = 'already_joined';
    expect(
      (await store.confirmPermission('link-token', db: db)).message,
      itemAlreadyAdded,
    );
    expect(await db.getAll('SELECT * FROM shared'), isEmpty);
    expect(
      requests.map((request) => jsonDecode(request.body)),
      List.filled(2, {'invitation_id': 'link-token'}),
    );
  });

  test('reusable link failures distinguish access denial from a connection failure', () async {
    await restoreTestSession();
    final store = DatabaseHelper.instance;
    for (final (error, message) in [
      ('42501', notAuthorized),
      ('PGRST202', invitationConnectionRequired),
      ('network', invitationConnectionRequired),
    ]) {
      reusableRpcError = error;
      expect(
        (await store.addPermission(User(itemId: 'trip'), db: db)).message,
        message,
      );
      expect((await store.confirmPermission('token', db: db)).message, message);
    }
    expect(await db.getAll('SELECT * FROM shared'), isEmpty);
  });

  test('missing and expired invitation links cannot grant access', () async {
    await restoreTestSession();
    final store = DatabaseHelper.instance;
    final expired = User(
      id: 'expired',
      itemId: 'trip',
      userEmail: 'alex@example.com',
      expirationDate: DateTime.utc(2000),
      fullAccess: true,
    );
    await db.execute(
      'INSERT INTO shared (item_id, user_id, full_access, user_email, expiration_date, id) VALUES (?, ?, ?, ?, ?, ?)',
      expired.toMap().values.toList(),
    );
    expect(
      (await store.confirmPermission('missing', db: db)).message,
      notAuthorized,
    );
    expect(
      (await store.confirmPermission(expired.id, db: db)).message,
      notAuthorized,
    );
    expect(
      (await db.getAll('SELECT user_id FROM shared')).single['user_id'],
      isNull,
    );
  });
}

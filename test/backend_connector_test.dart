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
import 'package:splizz/models/schema.dart';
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

}

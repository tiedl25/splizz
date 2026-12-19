import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:powersync/powersync.dart';
import 'package:splizz/data/app_config.dart';
import 'package:splizz/models/schema.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:logging/logging.dart';
final log = Logger('powersync-supabase');

/// Postgres Response codes that we cannot recover from by retrying.
final List<RegExp> fatalResponseCodes = [
  // Class 22 — Data Exception
  // Examples include data type mismatch.
  RegExp(r'^22...$'),
  // Class 23 — Integrity Constraint Violation.
  // Examples include NOT NULL, FOREIGN KEY and UNIQUE violations.
  RegExp(r'^23...$'),
  // INSUFFICIENT PRIVILEGE - typically a row-level security violation
  RegExp(r'^42501$'),
];

class BackendConnector extends PowerSyncBackendConnector {
  Future<void>? _refreshFuture;
  final SupabaseClient? _client;
  final String? _accountId;

  BackendConnector({SupabaseClient? client, String? accountId})
    : _client = client,
      _accountId = accountId;

  SupabaseClient get _supabase => _client ?? Supabase.instance.client;

  bool get _hasSyncAccount =>
      _accountId == null || _supabase.auth.currentUser?.id == _accountId;

  @override
  Future<PowerSyncCredentials?> fetchCredentials() async {
    await _refreshFuture;

    final session = _supabase.auth.currentSession;
    if (session == null || !_hasSyncAccount) {
      return null;
    }

    final token = session.accessToken;
    final userId = session.user.id;
    final expiresAt = session.expiresAt == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(session.expiresAt! * Duration.millisecondsPerSecond);

    if (!kIsWeb) await dotenv.load(fileName: 'keys.env');

    return PowerSyncCredentials(
      endpoint: kIsWeb
          ? AppConfig.webPowerSyncUrl
          : dotenv.get(AppConfig.isDebug ? 'POWERSYNC_DEBUG_URL' : 'POWERSYNC_URL'),
      token: token,
      userId: userId,
      expiresAt: expiresAt,
    );
  }

  @override
  void invalidateCredentials() {
    if (!_hasSyncAccount) return;
    // Trigger a session refresh if auth fails on PowerSync.
    // Generally, sessions should be refreshed automatically by Supabase.
    // However, in some cases it can be a while before the session refresh is
    // retried. We attempt to trigger the refresh as soon as we get an auth
    // failure on PowerSync.
    //
    // This could happen if the device was offline for a while and the session
    // expired, and nothing else attempt to use the session it in the meantime.
    //
    // Timeout the refresh call to avoid waiting for long retries,
    // and ignore any errors. Errors will surface as expired tokens.
    _refreshFuture = _supabase.auth
        .refreshSession()
        .timeout(const Duration(seconds: 5))
        .then((response) => null, onError: (error) => null);
  }

  @override
  Future<void> uploadData(PowerSyncDatabase database) async {
    final transaction = await database.getNextCrudTransaction();
    if (transaction == null) {
      return;
    }

    final supabase = _supabase;
    CrudEntry? lastOp;

    try {
      if (!_hasSyncAccount) throw StateError('Sign in to resume pending uploads');
      final edit = transaction.crud.firstOrNull;
      if (edit != null && edit.table == expenseEditsTable) {
        lastOp = edit;
        final payload = jsonDecode(edit.opData!['payload'] as String)
            as Map<String, dynamic>;
        // The remaining CRUD entries in this batch are the local projection
        // of this same edit, already represented by the complete snapshot.
        await supabase.rpc<void>(
          'save_expense_edit',
          params: {'edit_id': edit.id, ...payload},
        );
        await transaction.complete();
        return;
      }
      // The data that needs to be changed in the remote db
      for (var op in transaction.crud) {
        if (!_hasSyncAccount) throw StateError('Sign in to resume pending uploads');
        lastOp = op;

        final table = op.table;
        final id = op.id;
        final data = op.opData ?? {};

        switch (op.op) {
          case UpdateType.put:
            try {
              await supabase.from(table).insert({...data, 'id': id});
            } on PostgrestException catch (error) {
              // A new item is inserted before its owner grant, so the insert
              // must work with only INSERT access. A retry can hit its ID
              // after an earlier attempt already committed this row.
              final primaryKey =
                  table == 'members' ? 'member_pkey' : '${table}_pkey';
              final duplicatePrimaryKey =
                  error.message ==
                  'duplicate key value violates unique constraint "$primaryKey"';
              if (error.code != '23505' ||
                  (!duplicatePrimaryKey &&
                      error.details != 'Key (id)=($id) already exists.')) {
                rethrow;
              }
            }
            break;
          case UpdateType.patch:
            await supabase
              .from(table)
              .update(data)
              .eq('id', id);
            break;
          case UpdateType.delete:
            await supabase
              .from(table)
              .delete()
              .eq('id', id);
            break;
        }
      }

      // Completes the transaction and moves onto the next one
      await transaction.complete();
    } on PostgrestException catch (e) {
      if (_hasSyncAccount &&
          e.code != null &&
          fatalResponseCodes.any((re) => re.hasMatch(e.code!))) {
        /// Instead of blocking the queue with these errors,
        /// discard the (rest of the) transaction.
        ///
        /// Note that these errors typically indicate a bug in the application.
        /// If protecting against data loss is important, save the failing records
        /// elsewhere instead of discarding, and/or notify the user.
        log.severe('Data upload error - discarding $lastOp', e);
        await transaction.complete();
      } else {
        // Error may be retryable - e.g. network error or temporary server error.
        // Throwing an error here causes this call to be retried after a delay.
        rethrow;
      }
    }
  }
}

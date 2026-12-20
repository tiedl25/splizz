import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as path;
import 'package:powersync/powersync.dart';
import 'package:logging/logging.dart';
import 'package:powersync/attachments/attachments.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide User;
import 'package:uuid/uuid.dart';

import 'package:splizz/data/result.dart';
import 'package:splizz/data/storage_adapter.dart';
import 'package:splizz/data/supabase.dart';
import 'package:splizz/data/backend_connector.dart';
import 'package:splizz/resources/strings.dart';

import 'package:splizz/models/schema.dart';
import 'package:splizz/models/item.model.dart';
import 'package:splizz/models/member.model.dart';
import 'package:splizz/models/operation.model.dart';
import 'package:splizz/models/transaction.model.dart';
import 'package:splizz/models/user.model.dart';

class DatabaseHelper {
  DatabaseHelper._privateConstructor();
  static final DatabaseHelper instance = DatabaseHelper._privateConstructor();
  static final String _databaseName = "powersync.db";
  static final int _databaseVersion = 1;

  static PowerSyncDatabase? _database;
  Future<PowerSyncDatabase>? _openingDatabase;
  String? _webDatabaseAccountId;

  Future<PowerSyncDatabase> get database async {
    final accountId = kIsWeb ? currentUser?.id : null;
    final current = _database;
    if (current != null && (!kIsWeb || _webDatabaseAccountId == accountId)) {
      return current;
    }

    final opening = _openingDatabase ??= _openForAccount(accountId);
    try {
      final db = await opening;
      if (kIsWeb && currentUser?.id != _webDatabaseAccountId) {
        throw StateError('The signed-in account changed while opening Splizz');
      }
      return db;
    } finally {
      if (identical(_openingDatabase, opening)) _openingDatabase = null;
    }
  }

  Future<PowerSyncDatabase> _openForAccount(String? accountId) async {
    final previous = _database;
    _database = null;
    if (previous != null) await previous.close();

    final db = await _initDatabase();
    if (kIsWeb && currentUser?.id != accountId) {
      await db.close();
      throw StateError('The signed-in account changed while opening Splizz');
    }
    _webDatabaseAccountId = accountId;
    return _database = db;
  }

  bool _logoutInProgress = false;
  bool get logoutInProgress => _logoutInProgress;

  final logger = Logger('AttachmentQueue');
  late AttachmentQueue attachmentQueue;
  
  Future<String> getDatabasePath() async {
    if (kIsWeb) return _databaseName;
    final dir = await getApplicationSupportDirectory();
    return path.join(dir.path, _databaseName);
  }

  Future<void> connectToDatabase(PowerSyncDatabase db) async {
    final account = currentUser;
    if (account == null) throw StateError('Sign in before connecting to sync');
    final connector = BackendConnector(accountId: account.id);
    await db.connect(connector: connector);
  }

  Future<String?> _syncAccountId(PowerSyncDatabase db) async {
    final row = await db.getOptional(
      "SELECT account_id FROM $syncAccountTable WHERE id = 'active'",
    );
    return row?['account_id'] as String?;
  }

  Future<PowerSyncDatabase> _initDatabase({bool connect = true}) async {
    final account = connect ? currentUser : null;
    final path = kIsWeb && account?.isAnonymous == true
        ? 'guest-${account!.id}.db'
        : await getDatabasePath();

    final db =
        PowerSyncDatabase(schema: account != null ? schema : localSchema, path: path);
    await db.initialize();
    if (account != null) {
      final previousAccount = await _syncAccountId(db);
      if (previousAccount != null && previousAccount != account.id) {
        await db.disconnectAndClear(clearLocal: false);
      }
      await db.execute(
        "INSERT OR REPLACE INTO $syncAccountTable (id, account_id) VALUES ('active', ?)",
        [account.id],
      );
    }
    if (!kIsWeb) await initializeAttachmentQueue(db);

    if (account != null) {
      await connectToDatabase(db);
      if (!kIsWeb) await attachmentQueue.startSync();
    }

    return db;
  }

  Future<void> login({
    Future<void> Function(PowerSyncDatabase db)? synchronize,
  }) async {
    final account = currentUser;
    if (account == null) throw StateError('Sign in before importing offline data');
    final db = _database ??= await _initDatabase(connect: false);
    if (kIsWeb) _webDatabaseAccountId = account.id;
    final resuming = await _syncAccountId(db) == account.id;

    // Preserve the offline ledger until the synced copy is queued successfully.
    if (!kIsWeb) await attachmentQueue.stopSyncing();
    if (resuming) {
      await db.disconnect();
    } else {
      await db.disconnectAndClear(clearLocal: false);
      await db.execute('DELETE FROM $syncAccountTable');
    }
    await db.updateSchema(localSchema);
    final items = await getItems(db: db);
    final members = await getMembers(sort: false, db: db);
    for (final member in members.where((member) => member.email == 'thisIsMe')) {
      member.email = account.email;
    }
    final transactions = await getTransactions(db: db);
    final operations = await getOperations(sort: false, db: db);

    await db.updateSchema(schema);
    try {
      await (synchronize ?? _syncAfterLogin)(db);
      await _migrateOfflineData(
        db,
        items: items,
        members: members,
        transactions: transactions,
        operations: operations,
        accountId: account.id,
        accountEmail: account.email,
      );
    } catch (_) {
      if (!kIsWeb) await attachmentQueue.stopSyncing();
      if (resuming) {
        await db.disconnect();
      } else {
        await db.disconnectAndClear(clearLocal: false);
      }
      await db.updateSchema(localSchema);
      rethrow;
    }
  }

  Future<void> _syncAfterLogin(PowerSyncDatabase db) async {
    await connectToDatabase(db);
    await db.waitForFirstSync();
    if (kIsWeb) return;
    await attachmentQueue.startSync();
    try {
      await waitForAttachmentSync(db, timeout: const Duration(seconds: 10));
    } on TimeoutException {
      logger.warning('Timed out while waiting for attachment sync during login.');
    }
  }

  Future<void> waitForAttachmentSync(
    PowerSyncDatabase db, {
    Duration pollInterval = const Duration(milliseconds: 250),
    Duration? timeout,
  }) async {
    if (kIsWeb) return;
    final elapsed = Stopwatch()..start();
    while (true) {
      final rows = await db.getAll(
        'SELECT id, image FROM items WHERE image IS NOT NULL',
      );

      var allAttachmentsAvailable = true;

      for (final row in rows) {
        final imageName = row['image'] as String?;
        if (imageName == null) {
          continue;
        }

        final file = File(await _getAttachmentFilePath(imageName));
        if (!await file.exists()) {
          allAttachmentsAvailable = false;
          break;
        }
      }

      if (allAttachmentsAvailable) {
        return;
      }

      final remaining = timeout == null ? null : timeout - elapsed.elapsed;
      if (remaining != null && remaining <= Duration.zero) {
        throw TimeoutException('Attachments are unavailable', timeout);
      }
      await Future.delayed(
        remaining != null && remaining < pollInterval ? remaining : pollInterval,
      );
    }
  }

  Future<void> _migrateOfflineData(
    PowerSyncDatabase db, {
    required List<Item> items,
    required List<Member> members,
    required List<Transaction> transactions,
    required List<Operation> operations,
    required String accountId,
    required String? accountEmail,
  }) async {
    final permissions = [
      for (final item in items)
        User(itemId: item.id, userId: accountId, userEmail: accountEmail,
            fullAccess: true),
    ];

    await Future.wait(items.map((item) async {
      if (item.image != null) {
        final attachment = await uploadItemImage(item.image!, item.id);
        item.imagePath = attachment.filename;
      }
    }));

    final sql = [
      'INSERT INTO items (name, image, timestamp, id) VALUES (?, ?, ?, ?)',
      'INSERT INTO shared (item_id, user_id, full_access, user_email, expiration_date, id) VALUES (?, ?, ?, ?, ?, ?)',
      'INSERT INTO members (name, color, item_id, active, deleted, email, timestamp, id) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      'INSERT INTO transactions (description, value, date, member_id, item_id, payoff_id, deleted, timestamp, id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
      'INSERT INTO operations (value, item_id, member_id, transaction_id, timestamp, id) VALUES (?, ?, ?, ?, ?, ?)',
    ];

    final parameterSets = [
      items.map((item) => item.toMap().values.toList()).toList(),
      permissions
          .map((permission) => permission.toMap().values.toList())
          .toList(),
      members.map((member) => member.toMap().values.toList()).toList(),
      transactions
          .map((transaction) => transaction.toMap().values.toList())
          .toList(),
      operations.map((operation) => operation.toMap().values.toList()).toList(),
    ];

    await db.writeTransaction((tx) async {
      await tx.execute(
        "INSERT OR REPLACE INTO $syncAccountTable (id, account_id) VALUES ('active', ?)",
        [accountId],
      );
      for (var index = 0; index < sql.length; index++) {
        await tx.executeBatch(sql[index], parameterSets[index]);
      }
      for (final (table, ids) in [
        ('inactive_local_operations', operations.map((row) => row.id)),
        ('inactive_local_transactions', transactions.map((row) => row.id)),
        ('inactive_local_members', members.map((row) => row.id)),
        ('inactive_local_items', items.map((row) => row.id)),
      ]) {
        await tx.executeBatch('DELETE FROM $table WHERE id = ?', [
          for (final id in ids) [id],
        ]);
      }
    });
  }

  Future<void> logout() async {
    PowerSyncDatabase db = await instance.database;
    _logoutInProgress = true;

    // 1. Stop syncing attachments first
    try {
      if (!kIsWeb) await attachmentQueue.stopSyncing();
    } catch (error) {
      logger.warning('Failed to stop attachment syncing during logout.', error);
    }

    // 2. Disconnect and clear the SQLite database
    try {
      await db.disconnectAndClear().timeout(
        const Duration(seconds: 10),
        onTimeout: () {
          logger.warning('Timed out while clearing PowerSync during logout.');
        },
      );
    } catch (error) {
      logger.warning('Failed to disconnect and clear PowerSync during logout.', error);
    }

    // 3. Delete locally stored images/attachments
    try {
      if (!kIsWeb) await _clearLocalImages();
    } catch (error) {
      logger.warning('Failed to delete local images during logout.', error);
    } finally {
      _logoutInProgress = false;
      // 4. Finally, sign out of Supabase Auth
      await Supabase.instance.client.auth.signOut();
    }

    if (!kIsWeb) {
      final docDir = await getApplicationDocumentsDirectory();
      final imagesDir = Directory('${docDir.path}/attachments');
      await imagesDir.create(recursive: true);
    }

    if (kIsWeb) {
      _database = null;
      _webDatabaseAccountId = null;
    }
    await db.close();

    if (!kIsWeb) _database = await _initDatabase();
  }

  /// Helper method to delete the local images directory
  Future<void> _clearLocalImages() async {
    // Get the directory where your attachments are stored.
    // Replace this with the exact path logic your app uses to save images.
    final docDir = await getApplicationDocumentsDirectory();
    final imagesDir = Directory('${docDir.path}/attachments'); // e.g., 'attachments' folder

    if (await imagesDir.exists()) {
      // recursive: true deletes the folder and everything inside it
      await imagesDir.delete(recursive: true);
      logger.info('Successfully deleted local images directory.');
    }
  }

  static const _guestMembership = 'EXISTS (SELECT 1 FROM shared WHERE shared.item_id = items.id AND shared.user_id = ?)';

  String? get _webGuestId {
    if (!kIsWeb) return null;
    final user = currentUser;
    return user?.isAnonymous == true ? user?.id : null;
  }

  Stream<List<Map<String, dynamic>>> watchGroupIds(PowerSyncDatabase db) {
    final guestId = _webGuestId;
    return guestId == null
        ? db.watch('SELECT id FROM items')
        : db.watch(
            'SELECT id FROM items WHERE $_guestMembership',
            parameters: [guestId],
          );
  }

  Future<List<Item>> getItems({dynamic db}) async {
    db = db ?? await instance.database;

    final guestId = _webGuestId;
    final List<Map<String, dynamic>> rows = await (guestId == null
        ? db.getAll('SELECT * FROM items')
        : db.getAll('SELECT * FROM items WHERE $_guestMembership', [guestId]));
    final List<Item> items = rows.isNotEmpty ? rows.map(Item.fromMap).toList() : <Item>[];

    final futures = items.map<Future<void>>((item) async {
      item.balance = await getUserBalance(itemId: item.id, db: db);
      item.image = await _loadItemImage(db, item.id);
    });

    await Future.wait(futures);

    return items;
  }

  Future<Item> getItem(String id, {dynamic db}) async {
    db = db ?? await instance.database;

    final guestId = _webGuestId;
    final row = await (guestId == null
        ? db.get('SELECT * FROM items WHERE id = ?', [id])
        : db.get(
            'SELECT * FROM items WHERE id = ? AND $_guestMembership',
            [id, guestId],
          ));
    Item item = Item.fromMap(row);
    item.image = await _loadItemImage(db, item.id);

    List<Operation> operations = await getOperations(id: id, db: db);

    item.members = await getMembers(id: id, db: db);
    item.history = await getTransactions(id: id, db: db);

    item.members.forEach((m) {
      m.history = item.history.where((t) => t.memberId == m.id).toList();
      List<Transaction> balanceTransactions = item.history
          .where((t) =>
              t.payoffId == null &&
              t.description != "payoff" &&
              t.deleted == false)
          .toList();
      m.balance = List<double>.from(operations
          .where((o) =>
              o.memberId == m.id &&
              balanceTransactions.any((t) => t.id == o.transactionId))
          .map((e) => e.value)).sum;
      m.total = List<double>.from(
          m.history.where((t) => t.deleted == false).map((e) => e.value)).sum;
      m.payoff = List<double>.from(operations
          .where((o) =>
              o.memberId == m.id &&
              m.history.any(
                  (t) => t.payoffId == o.transactionId && t.deleted == false))
          .map((e) => e.value)).sum;
    });

    item.history.forEach((t) {
      t.operations = operations.where((o) => o.transactionId == t.id).toList();
      t.sortOperations();
    });

    return item;
  }

  Future<List<Member>> getMembers({String? id, sort = true, dynamic db}) async {
    db = db ?? await instance.database;

    final List<Map<String, dynamic>> rows = id == null
        ? await db.getAll('SELECT * FROM members')
        : await db.getAll('SELECT * FROM members WHERE item_id = ?', [id]);

    List<Member> members = rows.isNotEmpty
        ? rows.map((e) => Member.fromMap(e)).toList()
        : <Member>[];

    if (sort)
      members.sort((Member a, Member b) =>
          a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    return members;
  }

  Future<List<Transaction>> getTransactions({String? id, dynamic db}) async {
    db = db ?? await instance.database;

    final List<Map<String, dynamic>> rows = id == null
        ? await db.getAll(
            'SELECT * FROM transactions ORDER BY date ASC, timestamp ASC')
        : await db.getAll(
            'SELECT * FROM transactions WHERE item_id = ? ORDER BY date ASC, timestamp ASC',
            [id]);

    List<Transaction> transactions = rows.isNotEmpty
        ? rows.map((e) => Transaction.fromMap(e)).toList()
        : <Transaction>[];

    return transactions;
  }

  Future<List<Operation>> getTransactionOperations(String id,
      {dynamic db}) async {
    db = db ?? await instance.database;

    final List<Map<String, dynamic>> rows = await db
        .getAll('SELECT * FROM operations WHERE transaction_id = ?', [id]);
    List<Operation> operations = rows.isNotEmpty
        ? rows.map((e) => Operation.fromMap(e)).toList()
        : <Operation>[];

    operations.sort(
      (Operation a, Operation b) => b.value.compareTo(a.value),
    );

    return operations;
  }

  Future<List<Operation>> getOperations(
      {String? id, sort = true, dynamic db}) async {
    db = db ?? await instance.database;

    final List<Map<String, dynamic>> rows = id == null
        ? await db.getAll('SELECT * FROM operations')
        : await db.getAll('SELECT * FROM operations WHERE item_id = ?', [id]);
    List<Operation> operations = rows.isNotEmpty
        ? rows.map((e) => Operation.fromMap(e)).toList()
        : <Operation>[];

    if (sort)
      operations.sort(
        (Operation a, Operation b) => b.value.compareTo(a.value),
      );

    return operations;
  }

  Future<User> getPermission(String itemId, String userId, {dynamic db}) async {
    db = db ?? await instance.database;

    final List<Map<String, dynamic>> rows = await db.getAll(
        'SELECT * FROM shared WHERE item_id = ? AND user_id = ?',
        [itemId, userId]);
    if (rows.isEmpty) throw Exception("Permission not found");
    User user = User.fromMap(rows[0]);

    return user;
  }

  Future<bool> canEditItem(String itemId) async {
    final account = currentUser;
    if (account == null) return true;
    final db = await database;
    final row = await db.getOptional(
      'SELECT full_access FROM shared WHERE item_id = ? AND user_id = ?',
      [itemId, account.id],
    );
    return row?['full_access'] == 1;
  }

  Future<void> insertItem(Item item, {dynamic db}) async {
    db ??= await instance.database;

    Attachment attachment = await uploadItemImage(item.image!, item.id);
    item.imagePath = attachment.filename;

    await db.execute(
        'INSERT INTO items (name, image, timestamp, id) VALUES (?, ?, ?, ?)',
        item.toMap().values.toList());

    if (currentUser != null)
      await db.execute(
          'INSERT INTO shared (item_id, user_id, full_access, user_email, expiration_date, id) VALUES (?, ?, ?, ?, ?, ?)',
          User(
                  itemId: item.id,
                  userId: currentUser?.id,
                  userEmail: currentUser?.email,
                  fullAccess: true)
              .toMap()
              .values
              .toList());

    await Future.wait(
        item.members.map((member) => insertMember(member, db: db)));
    await Future.wait(item.history
        .map((transaction) => insertTransaction(transaction, db: db)));
  }

  Future<void> updateItem(Item item,
      {bool updateImage = false, dynamic db}) async {
    db ??= await instance.database;

    if (kIsWeb && updateImage && item.image != null) {
      final attachment = await uploadItemImage(item.image!, item.id);
      item.imagePath = attachment.filename;
    }

    await db.execute(
        'UPDATE items SET name = ?, image = ?, timestamp = ? WHERE id = ?',
        item.toMap().values.toList());

    await Future.wait(
        item.members.map((member) => updateMember(member, db: db)));
    await Future.wait(item.history
        .map((transaction) => updateTransaction(transaction, db: db)));

    if (!kIsWeb && updateImage && item.image != null) {
      await uploadItemImage(item.image!, item.id);
    }
  }

  Future<double> getUserBalance({String? itemId, dynamic db}) async {
    db = db ?? await instance.database;

    final List<Map<String, dynamic>> rows;
    if (itemId == null)
      rows = await db.getAll('SELECT * FROM members WHERE email = ?',
          [currentUser != null ? currentUser?.email : "thisIsMe"]);
    else
      rows = await db.getAll(
          'SELECT * FROM members WHERE item_id = ? AND email = ?',
          [itemId, currentUser != null ? currentUser?.email : "thisIsMe"]);

    List<Member> members = rows.isNotEmpty
        ? rows.map((e) => Member.fromMap(e)).toList()
        : <Member>[];

    await Future.wait(members.map((m) async {
      final balanceFuture = getBalance(m.id, m.itemId!, db: db);
      m.balance = await balanceFuture;
    }));

    return members.length > 0
        ? members.fold<double>(
            0.0, (previousValue, element) => previousValue + (element.balance))
        : 0;
  }

  Future<void> insertTransaction(Transaction transaction,
      {dynamic db, List<Transaction> payoffTransactions = const []}) async {
    db = db ?? await instance.database;

    final operations = List<Operation>.from(transaction.operations);

    await db.execute(
        'INSERT INTO transactions (description, value, date, member_id, item_id, payoff_id, deleted, timestamp, id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
        transaction.toMap().values.toList());

    if (payoffTransactions.isNotEmpty) {
      await Future.wait(payoffTransactions
          .map((t) => updateTransaction(t..payoffId = transaction.id, db: db)));
    }

    await Future.wait(
        operations.map((operation) => insertOperation(operation, db: db)));
  }

  Future<void> updateTransaction(Transaction transaction, {dynamic db}) async {
    db = db ?? await instance.database;

    final operations = List<Operation>.from(transaction.operations);

    await db.execute(
        'UPDATE transactions SET description = ?, value = ?, date = ?, member_id = ?, item_id = ?, payoff_id = ?, deleted = ?, timestamp = ? WHERE id = ?',
        transaction.toMap().values.toList());

    await Future.wait(
        operations.map((operation) => updateOperation(operation, db: db)));
  }

  Future<void> saveEditedTransaction(
    Transaction transaction, {
    PowerSyncDatabase? db,
  }) async {
    final target = db ?? await database;
    await target.writeTransaction((context) async {
      if (target.schema.tables.any((table) => table.name == expenseEditsTable)) {
        await context.execute(
          'INSERT INTO $expenseEditsTable (id, payload) VALUES (?, ?)',
          [
            const Uuid().v4(),
            jsonEncode({
              'expense': transaction.toMap(),
              'splits': transaction.operations.map((row) => row.toMap()).toList(),
            }),
          ],
        );
      }
      final previous = await getTransactionOperations(transaction.id, db: context);
      final previousIds = previous.map((operation) => operation.id).toSet();
      final currentIds = transaction.operations.map((operation) => operation.id).toSet();

      await updateTransaction(transaction, db: context);
      for (final operation in previous) {
        if (!currentIds.contains(operation.id)) {
          await deleteOperation(operation, db: context);
        }
      }
      for (final operation in transaction.operations) {
        if (!previousIds.contains(operation.id)) {
          await insertOperation(operation, db: context);
        }
      }
    });
  }

  Future<void> insertMember(Member member, {dynamic db}) async {
    db = db ?? await instance.database;

    await db.execute(
        'INSERT INTO members (name, color, item_id, active, deleted, email, timestamp, id) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
        member.toMap().values.toList());
  }

  Future<void> updateMember(Member member, {dynamic db}) async {
    db = db ?? await instance.database;

    await db.execute(
        'UPDATE members SET name = ?, color = ?, item_id = ?, active = ?, deleted = ?, email = ?, timestamp = ? WHERE id = ?',
        member.toMap().values.toList());
  }

  Future<void> insertOperation(Operation operation, {dynamic db}) async {
    db = db ?? await instance.database;

    await db.execute(
        'INSERT INTO operations (value, item_id, member_id, transaction_id, timestamp, id) VALUES (?, ?, ?, ?, ?, ?)',
        operation.toMap().values.toList());
  }

  Future<void> updateOperation(Operation operation, {dynamic db}) async {
    db = db ?? await instance.database;

    await db.execute(
        'UPDATE operations SET value = ?, item_id = ?, member_id = ?, transaction_id = ?, timestamp = ? WHERE id = ?',
        operation.toMap().values.toList());
  }

  Future<Result> addPermission(User permission, {dynamic db}) async {
    if (currentUser == null) {
      return Result.failure(notAuthorized);
    }

    if (permission.userEmail == null) {
      final itemId = permission.itemId;
      if (itemId == null) return Result.failure(notAuthorized);
      return _createReusableInvitation(itemId, permission.fullAccess);
    }

    if (permission.userEmail == currentUser!.email) {
      return Result.failure(cannotShareWithYourself);
    }

    db = db ?? await instance.database;
    final row = await db.getAll(
        'SELECT * FROM shared WHERE item_id = ? and user_email = ?',
        [permission.itemId, permission.userEmail]);

    if (row.isNotEmpty) {
      final existingPermission = User.fromMap(row[0]);
      if (existingPermission.expirationDate == null)
        return Result.failure(alreadyGrantedAccess);

      existingPermission.fullAccess = permission.fullAccess;
      existingPermission.expirationDate = permission.expirationDate;

      permission = existingPermission;

      await db.execute(
          'UPDATE shared SET full_access = ?, expiration_date = ? WHERE item_id = ? and user_email = ?',
          [
            permission.fullAccess ? 1 : 0,
            permission.expirationDate?.toString(),
            permission.itemId,
            permission.userEmail
          ]);
    } else {
      await db.execute(
          'INSERT INTO shared (item_id, user_id, full_access, user_email, expiration_date, id) VALUES (?, ?, ?, ?, ?, ?)',
          permission.toMap().values.toList());
    }

    return Result.success(permission);
  }

  Future<Result> _createReusableInvitation(String itemId, bool fullAccess) async {
    try {
      final id = await Supabase.instance.client.rpc<String>(
        'create_reusable_item_invitation',
        params: {'target_item_id': itemId, 'grant_full_access': fullAccess},
      );
      return Result.success(User(id: id, itemId: itemId, fullAccess: fullAccess));
    } on PostgrestException catch (error) {
      return Result.failure(
        error.code == '42501' ? notAuthorized : invitationConnectionRequired,
      );
    } on Exception {
      return Result.failure(invitationConnectionRequired);
    }
  }

  Future<Result> confirmPermission(String permissionId, {dynamic db}) async {
    if (!loggedIn) return Result.failure(logInForSharing);
    db = db ?? await instance.database;

    final row =
        await db.getOptional('SELECT * FROM shared WHERE id = ?', [permissionId]);
    if (row == null ||
        (row['user_email'] as String?)?.trim().isNotEmpty != true) {
      try {
        final status = await Supabase.instance.client.rpc<String>(
          'claim_reusable_item_invitation',
          params: {'invitation_id': permissionId},
        );
        return switch (status) {
          'joined' => Result.success(null),
          'already_joined' => Result.failure(itemAlreadyAdded),
          _ => Result.failure(notAuthorized),
        };
      } on PostgrestException catch (error) {
        return Result.failure(
          error.code == '42501' ? notAuthorized : invitationConnectionRequired,
        );
      } on Exception {
        return Result.failure(invitationConnectionRequired);
      }
    }

    final permission = User.fromMap(row);
    final expiration = permission.expirationDate;
    if (permission.userEmail != currentUser?.email ||
        (expiration != null && !expiration.isAfter(DateTime.now()))) {
      return Result.failure(notAuthorized);
    }

    permission.userId = currentUser?.id;
    permission.expirationDate = null;

    final existing = await db.getOptional(
      'SELECT id FROM shared WHERE item_id = ? AND user_id = ?',
      [permission.itemId, permission.userId],
    );
    if (existing != null) return Result.failure(itemAlreadyAdded);

    await db.execute(
      'UPDATE shared SET item_id = ?, user_id = ?, full_access = ?, user_email = ?, expiration_date = ? WHERE id = ?',
      permission.toMap().values.toList(),
    );
    return Result.success(null);
  }

  Future<void> deleteItem(Item item, {dynamic db}) async {
    db = db ?? await instance.database;

    if (currentUser != null) {
      User user = await getPermission(item.id, userId!, db: db);
      if (user.fullAccess == false) {
        await db.execute(
          'DELETE FROM shared WHERE item_id = ? AND user_id = ?',
          [item.id, user.userId],
        );
        return;
      }
    }

    item.members = await getMembers(id: item.id, db: db);
    item.history = await getTransactions(id: item.id, db: db);

    await Future.wait(item.history
        .map((transaction) => deleteTransaction(transaction, db: db)));
    await Future.wait(
        item.members.map((member) => deleteMember(member, db: db)));

    final storedItem = await db.getOptional(
      'SELECT image FROM items WHERE id = ?', [item.id],
    );
    if (storedItem?['image'] != null) {
      await deleteItemImage(item.id, db: db);
    }

    await db.execute('DELETE FROM items WHERE id = ?', [item.id]);

    if (currentUser != null) await deleteUser(item.id, db: db);
  }

  Future<void> deleteTransaction(Transaction transaction, {dynamic db}) async {
    db = db ?? await instance.database;

    transaction.operations =
        await getTransactionOperations(transaction.id, db: db);

    await Future.wait(transaction.operations
        .map((operation) => deleteOperation(operation, db: db)));

    await db.execute('DELETE FROM transactions WHERE id = ?', [transaction.id]);
  }

  Future<void> deleteMember(Member member, {dynamic db}) async {
    db = db ?? await instance.database;

    await db.execute('DELETE FROM members WHERE id = ?', [member.id]);
  }

  Future<void> markMemberDeleted(Member member, {dynamic db}) async {
    db = db ?? await instance.database;

    member.deleted = true;

    await db.execute('UPDATE members SET deleted = ? WHERE id = ?',
        [member.deleted, member.id]);
  }

  Future<void> deleteOperation(Operation operation, {dynamic db}) async {
    db = db ?? await instance.database;

    await db.execute('DELETE FROM operations WHERE id = ?', [operation.id]);
  }

  Future<void> deleteUser(String id, {dynamic db}) async {
    db = db ?? await instance.database;

    await db.execute('DELETE FROM shared WHERE item_id = ?', [id]);

  }

  Future<double> getBalance(String memberId, String itemId,
      {dynamic db}) async {
    db = db ?? await instance.database;

    final List<Map<String, dynamic>> rows = await db.getAll(
        'SELECT * FROM transactions WHERE item_id = ? AND deleted = ? AND description != ? AND payoff_id IS NULL',
        [itemId, false, "payoff"]);
    List<Transaction> transactions =
        rows.isNotEmpty ? rows.map((e) => Transaction.fromMap(e)).toList() : [];

    if (transactions.isEmpty) return 0;

    List transactionsNotDeleted = transactions.map((t) => t.id).toList();

    final List<Map<String, dynamic>> rows2 = await db
        .getAll('SELECT * FROM operations WHERE member_id = ?', [memberId]);
    List<Operation> operations =
        rows2.isNotEmpty ? rows2.map((e) => Operation.fromMap(e)).toList() : [];

    if (operations.isEmpty) return 0;

    double balance = List<double>.from(operations
        .where((o) => transactionsNotDeleted.contains(o.transactionId))
        .map((e) => e.value)).sum;

    return balance;
  }

  Future<void> initializeAttachmentQueue(PowerSyncDatabase db) async {
    attachmentQueue = AttachmentQueue(
      db: db,
      remoteStorage: SupabaseStorageAdapter(),
      localStorage: await getLocalStorage(),

      // Define which attachments exist in your data model
      watchAttachments: () => db.watch('''
        SELECT id, image 
        FROM items 
        WHERE image IS NOT NULL
      ''').map(
        (results) => [
          for (final row in results)
            WatchedAttachmentItem(
              id: row['id'] as String,
              filename: row['image'] as String,
            )
        ],
      ),

      // Optional configuration
      syncInterval: const Duration(seconds: 30), // Sync every 30 seconds
      downloadAttachments: true, // Auto-download referenced files
      archivedCacheLimit: 100, // Keep 100 archived files before cleanup
      logger: logger,
    );
  }

  Future<Attachment> uploadItemImage(
    Uint8List image,
    String id,
  ) async {
    if (kIsWeb) {
      final attachment = Attachment(id: id, filename: '$id.jpg');
      await SupabaseStorageAdapter().uploadFile(Stream.value(image), attachment);
      return attachment;
    }

    final attachment = await attachmentQueue.saveFile(
      id: id,
      data: Stream.value(image),
      mediaType: 'image/jpeg',
      fileExtension: 'jpg',

      // updateHook runs in same transaction, ensuring atomicity
      updateHook: (context, attachment) async {
        await context.execute(
          'UPDATE items SET image = ? WHERE id = ?',
          [attachment.filename, id],
        );
      },
    );

    return attachment;
  }

  Future<String?> getItemImagePath(
    PowerSyncDatabase db,
    String id,
  ) async {
    final item = await db.getOptional(
      'SELECT id, image FROM items WHERE id = ?',
      [id],
    );

    if (item == null || item['image'] == null) {
      return null;
    }

    final imageName = item['image'] as String;
    if (kIsWeb) return imageName;

    final attachmentPath = await _getAttachmentFilePath(imageName);
    if (await File(attachmentPath).exists()) {
      return attachmentPath;
    }

    return null;
  }

  Future<Uint8List?> _loadItemImage(PowerSyncDatabase db, String id) async {
    final imagePath = await getItemImagePath(db, id);
    if (imagePath == null) return null;
    if (!kIsWeb) return File(imagePath).readAsBytes();

    try {
      final stream = await SupabaseStorageAdapter().downloadFile(
        Attachment(id: id, filename: imagePath),
      );
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in stream) {
        bytes.add(chunk);
      }
      return bytes.takeBytes();
    } on Exception catch (error) {
      logger.warning('Failed to load image for item $id', error);
      return null;
    }
  }

  Future<String> _getAttachmentFilePath(String filename) async {
    final appDocDir = await getApplicationDocumentsDirectory();
    return '${appDocDir.path}/attachments/$filename';
  }

  Future<void> deleteItemImage(
    String id, {
    PowerSyncDatabase? db,
  }) async {
    if (kIsWeb) {
      final database = db ?? await this.database;
      final imagePath = await getItemImagePath(database, id);
      if (imagePath == null) return;
      await SupabaseStorageAdapter().deleteFile(
        Attachment(id: id, filename: imagePath),
      );
      await database.execute('UPDATE items SET image = NULL WHERE id = ?', [id]);
      return;
    }

    await attachmentQueue.deleteFile(
      attachmentId: id,

      // updateHook ensures atomic deletion
      updateHook: (context, attachment) async {
        await context.execute(
          'UPDATE items SET image = NULL WHERE id = ?',
          [id],
        );
      },
    );

    print('Photo queued for deletion');
    // The queue will:
    // 1. Delete from remote storage
    // 2. Delete local file
    // 3. Remove attachment record
  }
}

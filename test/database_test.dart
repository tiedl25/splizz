import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:powersync/powersync.dart';
import 'package:splizz/data/database.dart';
import 'package:splizz/models/item.model.dart';
import 'package:splizz/models/member.model.dart';
import 'package:splizz/models/operation.model.dart';
import 'package:splizz/models/schema.dart';
import 'package:splizz/models/transaction.model.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final store = DatabaseHelper.instance;
  final date = DateTime.utc(2025, 6, 12);
  late PowerSyncDatabase db;

  setUp(() async {
    final directory = await Directory.systemTemp.createTemp('splizz-test-');
    addTearDown(() => directory.delete(recursive: true));
    db = PowerSyncDatabase(
      schema: localSchema,
      path: '${directory.path}/test.db',
    );
    addTearDown(db.close);
    await db.initialize();
  });

  Transaction expense(String id, {bool deleted = false}) => Transaction(
    id: id,
    itemId: 'trip',
    memberId: 'alex',
    description: 'Dinner',
    date: date,
    timestamp: date,
    value: 30,
    deleted: deleted,
    operations: [
      Operation(
        id: '$id-share',
        itemId: 'trip',
        memberId: 'sam',
        transactionId: id,
        value: -30,
      ),
      Operation(
        id: '$id-payment',
        itemId: 'trip',
        memberId: 'alex',
        transactionId: id,
        value: 30,
      ),
    ],
  );

  test('hydrates ledger history and excludes settled and deleted expenses from balances', () async {
    final item = Item(id: 'trip', name: 'Trip', timestamp: date);
    await db.execute(
      'INSERT INTO items (name, image, timestamp, id) VALUES (?, ?, ?, ?)',
      item.toMap().values.toList(),
    );
    for (final (id, name) in [('sam', 'Sam'), ('alex', 'alex')]) {
      await store.insertMember(
        Member(id: id, itemId: item.id, name: name, color: 1),
        db: db,
      );
    }
    await store.insertTransaction(expense('current'), db: db);
    await store.insertTransaction(expense('deleted', deleted: true), db: db);
    final settled = expense('settled');
    await store.insertTransaction(settled, db: db);
    final payoff = Transaction.payoff(id: 'payoff', timestamp: date)
      ..itemId = item.id
      ..addOperation(
        Operation(
          itemId: item.id,
          memberId: 'alex',
          transactionId: 'payoff',
          value: -30,
        ),
      );
    await store.insertTransaction(
      payoff,
      payoffTransactions: [settled],
      db: db,
    );

    final reloaded = await store.getItem(item.id, db: db);
    expect(reloaded.members.map((member) => member.id), ['alex', 'sam']);
    expect(reloaded.members.map((member) => member.balance), [30, -30]);
    expect(reloaded.members.first.total, 60);
    expect(reloaded.members.first.payoff, -30);
    expect(
      reloaded.history.singleWhere((t) => t.id == 'settled').payoffId,
      'payoff',
    );
    expect(
      reloaded.history
          .singleWhere((t) => t.id == 'current')
          .operations
          .map((o) => o.value),
      [30, -30],
    );
    expect(await store.getBalance('alex', item.id, db: db), 30);
    expect(await store.getBalance('sam', item.id, db: db), -30);
    expect(await store.getBalance('missing', item.id, db: db), 0);
    expect(await store.getBalance('alex', 'missing', db: db), 0);
  });

  test(
    'updates operation amounts and removes them when an expense is deleted',
    () async {
      final transaction = expense('meal');
      await store.insertTransaction(transaction, db: db);
      transaction.description = 'Updated dinner';
      transaction.value = 25;
      transaction.operations.first.value = -25;
      transaction.operations.last.value = 25;
      await store.updateTransaction(transaction, db: db);
      final saved = (await store.getTransactions(db: db)).single;
      expect(saved.description, 'Updated dinner');
      expect(saved.value, 25);
      expect(
        (await store.getTransactionOperations(
          saved.id,
          db: db,
        )).map((o) => o.value),
        [25, -25],
      );

      await store.deleteTransaction(saved, db: db);
      expect(await store.getTransactions(id: 'trip', db: db), isEmpty);
      expect(await store.getOperations(db: db, sort: false), isEmpty);
    },
  );

  test('updates, marks and removes a persisted member', () async {
    final member = Member(id: 'alex', itemId: 'trip', name: 'Alex', color: 1);
    await store.insertMember(member, db: db);
    member.name = 'Renamed';
    member.active = false;
    await store.updateMember(member, db: db);
    var saved = (await store.getMembers(db: db, sort: false)).single;
    expect(saved.name, 'Renamed');
    expect(saved.active, isFalse);
    await store.markMemberDeleted(saved, db: db);
    saved = (await store.getMembers(id: 'trip', db: db)).single;
    expect(saved.deleted, isTrue);
    await store.deleteMember(saved, db: db);
    expect(await store.getMembers(db: db), isEmpty);
  });
}

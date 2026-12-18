import 'package:flutter_test/flutter_test.dart';
import 'package:splizz/models/item.model.dart';
import 'package:splizz/models/member.model.dart';
import 'package:splizz/models/operation.model.dart';
import 'package:splizz/models/transaction.model.dart';
import 'package:splizz/models/user.model.dart';
import 'package:splizz/resources/helper.dart';

void main() {
  final date = DateTime.utc(2025, 6, 12, 14, 30);

  group('database records', () {
    test('item preserves its persisted fields', () {
      final row = {
        'id': 'trip',
        'name': 'Trip',
        'image': 'trip.jpg',
        'timestamp': date.toString(),
      };
      final item = Item.fromMap(row);
      expect(item.toMap(), row);
      expect(item.members, isEmpty);
      expect(item.history, isEmpty);
      expect(item.toString(), 'Item(id: trip, name: Trip)');
    });

    test('member preserves active and deleted flags and email', () {
      final row = {
        'id': 'alex',
        'name': 'Alex',
        'item_id': 'trip',
        'color': 0xff0000ff,
        'active': 0,
        'deleted': 1,
        'email': 'alex@example.com',
        'timestamp': date.toString(),
      };
      final member = Member.fromMap(row);
      expect(member.active, isFalse);
      expect(member.deleted, isTrue);
      expect(member.toMap(), row);
      expect(Member.fromMember(member), member);
      expect(Member.fromMember(member, name: 'Sam'), isNot(member));
    });

    test('transaction preserves settlement, date and deletion', () {
      final row = {
        'id': 'meal',
        'description': 'Dinner',
        'value': 27.5,
        'item_id': 'trip',
        'member_id': 'alex',
        'payoff_id': 'settlement',
        'deleted': 1,
        'date': date.toString(),
        'timestamp': date.toString(),
      };
      final transaction = Transaction.fromMap(row);
      expect(transaction.toMap(), row);
      expect(transaction.formatDate(), '12.6.2025');
      final copy = Transaction.copy(transaction);
      expect(copy, transaction);
      copy.restore();
      expect(copy, isNot(transaction));
      expect(copy.isSimilar(transaction), isTrue);
      copy.addOperation(Operation(value: 27.5));
      expect(transaction.operations, isEmpty);
      expect(transaction.deleted, isTrue);
    });

    test('operation preserves foreign keys and copies its amount', () {
      final row = {
        'id': 'share',
        'item_id': 'trip',
        'member_id': 'alex',
        'transaction_id': 'meal',
        'value': -12.75,
        'timestamp': date.toString(),
      };
      final operation = Operation.fromMap(row);
      final copy = Operation.copy(operation);
      expect(copy.toMap(), row);
      copy.value = 0;
      expect(operation.toMap(), row);
    });

    for (final (fullAccess, expiration) in [(true, date), (false, null)]) {
      test('permission round trips with fullAccess=$fullAccess', () {
        final row = {
          'id': 'permission',
          'item_id': 'trip',
          'user_id': 'alex',
          'full_access': fullAccess ? 1 : 0,
          'user_email': 'alex@example.com',
          'expiration_date': expiration?.toString(),
        };
        expect(User.fromMap(row).toMap(), row);
      });
    }
  });

  group('expense ledger', () {
    late Member alex;
    late Member sam;
    late Item item;

    setUp(() {
      alex = Member(id: 'alex', name: 'Alex', color: 1);
      sam = Member(id: 'sam', name: 'Sam', color: 2);
      item = Item(id: 'trip', name: 'Trip', members: [alex, sam]);
    });

    Transaction expense({bool deleted = false, String? payoffId}) =>
        Transaction(
          id: 'meal',
          memberId: alex.id,
          description: 'Dinner',
          value: 30,
          date: date,
          deleted: deleted,
          payoffId: payoffId,
        );

    void record(Transaction transaction) {
      item.addTransaction(0, transaction, [
        {'listId': 0, 'id': alex.id, 'balance': 10.0},
        {'listId': 1, 'id': sam.id, 'balance': 20.0},
      ]);
    }

    test('records unequal shares and reverses them on deletion', () {
      final transaction = expense();
      record(transaction);

      expect(item.history.single, same(transaction));
      expect(alex.history.single, same(transaction));
      expect(sam.history, isEmpty);
      expect([alex.total, sam.total], [30, 0]);
      expect([alex.balance, sam.balance], [20, -20]);
      expect(transaction.operations.map((operation) => operation.value), [
        30,
        -10,
        -20,
      ]);
      for (final operation in transaction.operations) {
        expect(operation.itemId, item.id);
        expect(operation.transactionId, transaction.id);
      }

      item.deleteTransaction(transaction);
      expect(item.history.single.deleted, isTrue);
      expect([alex.total, sam.total], [0, 0]);
      expect([alex.balance, sam.balance], [0, 0]);
    });

    test(
      'skips deleted members when resolving expense participant indices',
      () {
        item.members.insert(
          0,
          Member(name: 'Former member', color: 3, deleted: true),
        );
        record(expense());
        expect(item.members.first.balance, 0);
        expect([alex.balance, sam.balance], [20, -20]);
      },
    );

    test('does not create new operations for deleted history', () {
      final transaction = expense(deleted: true);
      record(transaction);
      expect(item.history.single.deleted, isTrue);
      expect(transaction.operations, isEmpty);
      expect(sam.balance, 0);
    });

    test('deleting a settled expense leaves current balances intact', () {
      final transaction = expense(payoffId: 'settlement');
      record(transaction);
      alex.balance = 3;
      sam.balance = -3;
      item.deleteTransaction(transaction);
      expect(transaction.deleted, isTrue);
      expect(alex.total, 0);
      expect([alex.balance, sam.balance], [3, -3]);
    });

    test('settlement saves reversing operations and clears balances', () {
      record(expense());
      item.payoff();

      final payoff = item.history.last;
      expect(payoff.description, 'payoff');
      expect(payoff.memberId, isNull);
      expect(payoff.itemId, item.id);
      expect(payoff.operations.map((operation) => operation.value), [-20, 20]);
      expect([alex.balance, sam.balance], [0, 0]);
      expect(alex.total, 30);
    });

    test(
      'payoff plan splits a creditor across debtors without changing balances',
      () {
        alex.balance = 30;
        sam.balance = -20;
        final taylor = Member(
          id: 'taylor',
          name: 'Taylor',
          color: 3,
          balance: -10,
        );
        item.addMember(taylor);
        item.addMember(
          Member(name: 'Rounding residue', color: 4, balance: 0.004),
        );

        final plan = item.calculatePayoff();
        expect(plan.length, 2);
        final payments = {
          for (final entry in plan.entries)
            entry.key.id: entry.value.single.balance.abs(),
        };
        expect(payments, {'sam': 20, 'taylor': 10});
        expect(
          plan.values.expand((receivers) => receivers).map((m) => m.id),
          everyElement(alex.id),
        );
        expect([alex.balance, sam.balance, taylor.balance], [30, -20, -10]);
      },
    );

    test('copy preserves ledger identity and owns its history list', () {
      record(expense());
      final copy = Item.copyWith(item: item, name: 'Renamed');
      expect(copy.id, item.id);
      expect(copy.timestamp, item.timestamp);
      expect(copy.name, 'Renamed');
      expect(copy.history.single, isNot(same(item.history.single)));
      copy.history.clear();
      expect(item.history, hasLength(1));
    });

    test('member can track history and total independently of balance', () {
      final transaction = expense();
      alex.add(10);
      alex.addTransaction(transaction, balance: false);
      expect(alex.total, 30);
      expect(alex.balance, 10);
      alex.deleteTransaction(transaction);
      expect(alex.total, 0);
      expect(alex.balance, -20);
      alex.pushTransaction(expense());
      expect(alex.history, hasLength(2));
      alex.compensate();
      expect(alex.total, alex.balance);
    });
  });

  test('approximatelyZero uses an exclusive symmetric tolerance', () {
    expect(approximatelyZero(0), isTrue);
    expect(approximatelyZero(-0.004), isTrue);
    expect(approximatelyZero(0.005), isFalse);
    expect(approximatelyZero(-0.005), isFalse);
    expect(approximatelyZero(0.02, 0.03), isTrue);
  });
}

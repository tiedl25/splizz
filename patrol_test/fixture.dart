import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:patrol/patrol.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:splizz/data/database.dart';
import 'package:splizz/main.dart';
import 'package:splizz/models/item.model.dart';
import 'package:splizz/models/member.model.dart';
import 'package:splizz/models/operation.model.dart';
import 'package:splizz/models/transaction.model.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide User;
import 'package:splizz/ui/widgets/imageSelection.dart';

Future<Item> openFixture(
  PatrolIntegrationTester $,
  String name, {
  bool withPayoff = false,
}) async {
  await Supabase.initialize(
    url: 'https://splizz.invalid',
    publishableKey: 'offline-device-test',
    authOptions: const FlutterAuthClientOptions(
      autoRefreshToken: false,
      detectSessionInUri: false,
      localStorage: EmptyLocalStorage(),
    ),
  );
  final prefs = await SharedPreferences.getInstance();
  await prefs.setBool('offline', true);
  final cover = await rootBundle.load('images/image_2.jpg');
  final item = Item(
    name: '$name ${DateTime.now().microsecondsSinceEpoch}',
    image: Uint8List.sublistView(cover),
  );
  final alex = Member(
    name: 'Alex',
    itemId: item.id,
    color: Colors.amber.toARGB32(),
  );
  final sam = Member(
    name: 'Sam',
    itemId: item.id,
    color: Colors.blue.toARGB32(),
  );
  item.members.addAll([alex, sam]);
  final store = DatabaseHelper.instance;
  await store.insertItem(item);

  if (withPayoff) {
    final date = DateTime.utc(2025, 6, 12);
    final expense =
        Transaction(
            description: 'Emulator dinner',
            itemId: item.id,
            memberId: alex.id,
            date: date,
            timestamp: date,
            value: 30,
          )
          ..operations.addAll([
            Operation(itemId: item.id, memberId: alex.id, value: 30),
            Operation(itemId: item.id, memberId: sam.id, value: -30),
          ]);
    for (final operation in expense.operations) {
      operation.transactionId = expense.id;
    }
    await store.insertTransaction(expense);
    final payoffDate = date.add(const Duration(days: 1));
    final payoff = Transaction.payoff(date: payoffDate, timestamp: payoffDate)
      ..itemId = item.id;
    payoff.operations.addAll([
      Operation(
        itemId: item.id,
        memberId: alex.id,
        transactionId: payoff.id,
        value: -30,
      ),
      Operation(
        itemId: item.id,
        memberId: sam.id,
        transactionId: payoff.id,
        value: 30,
      ),
    ]);
    await store.insertTransaction(payoff, payoffTransactions: [expense]);
  }

  await $.pumpWidget(MyApp(sharedPreferences: prefs));
  await $(item.name).tap();
  return item;
}

Future<void> saveCroppedCover(PatrolIntegrationTester $, Item item) async {
  final changedCover = find.byWidgetPredicate(
    (widget) =>
        widget is ImageSelection &&
        widget.state.imageFile != null &&
        widget.state.imageFile != widget.state.item.image,
  );
  await $(changedCover).waitUntilExists();
  final cropped = $.tester
      .widget<ImageSelection>(changedCover)
      .state
      .imageFile!;
  expect(cropped, isNot(orderedEquals(item.image!)));
  await $(Icons.done).tap();

  final store = DatabaseHelper.instance;
  final db = await store.database;
  await db
      .watch(
        'SELECT * FROM attachments_queue WHERE id = ?',
        parameters: [item.id],
      )
      .asyncMap((_) => store.getItem(item.id))
      .firstWhere((saved) => listEquals(saved.image, cropped))
      .timeout(const Duration(seconds: 10));
}

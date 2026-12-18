import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:splizz/models/item.model.dart';
import 'package:splizz/models/member.model.dart';
import 'package:splizz/models/operation.model.dart';
import 'package:splizz/models/transaction.model.dart';
import 'package:splizz/ui/widgets/transactionList.dart';
import 'package:splizz/ui/widgets/transactionMemberBar.dart';
import 'package:splizz/ui/widgets/transactionPieChart.dart';

void main() {
  testWidgets('Pie chart defaults to unequal shares and can be toggled inline',
      (tester) async {
    final members = [
      for (final name in ['Alex', 'Sam', 'Taylor'])
        Member(id: name, name: name, color: Colors.blue.toARGB32()),
    ];
    final item = Item(name: 'Trip', members: members);
    final controllers = [TransactionTileController(), TransactionTileController()];
    addTearDown(() {
      for (final controller in controllers) {
        controller.dispose();
      }
    });
    final transactions = [
      for (final (label, firstShare, secondShare) in [
        ('Dinner', 12.0, 8.0),
        ('Lunch', 10.0, 10.0),
      ])
        Transaction(
          description: label,
          value: 20,
          date: DateTime(2026, 12, 16),
          memberId: members.first.id,
          operations: [
            Operation(memberId: members[0].id, value: 20),
            Operation(memberId: members[1].id, value: -firstShare),
            Operation(memberId: members[2].id, value: -secondShare),
          ],
        ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              for (final (index, transaction) in transactions.indexed)
                Builder(
                  builder: (context) => TransactionTile(
                    controller: controllers[index],
                    groupControllers: controllers,
                    item: item,
                    transaction: transaction,
                    context: context,
                    onPressed: () {},
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.text('Dinner'));
    await tester.pumpAndSettle();
    expect(find.byType(TransactionPieChart), findsOneWidget);

    await tester.tap(find.byIcon(Icons.pie_chart));
    await tester.pumpAndSettle();
    expect(controllers[0].isExpanded, isTrue);
    expect(find.byType(TransactionMemberBar), findsOneWidget);

    await tester.tap(find.text('Lunch'));
    await tester.pumpAndSettle();
    expect(controllers[0].isExpanded, isFalse);
    expect(find.byType(TransactionPieChart), findsNothing);

    await tester.tap(find.byIcon(Icons.pie_chart).hitTestable());
    await tester.pumpAndSettle();
    expect(controllers[1].isExpanded, isTrue);
    expect(find.byType(TransactionPieChart).hitTestable(), findsOneWidget);

    await tester.tap(find.text('Lunch'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lunch'));
    await tester.pumpAndSettle();
    expect(find.byType(TransactionPieChart), findsNothing);
  });
}

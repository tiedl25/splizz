import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:splizz/bloc/detailview_bloc.dart';
import 'package:splizz/models/item.model.dart';
import 'package:splizz/models/member.model.dart';
import 'package:splizz/models/transaction.model.dart';
import 'package:splizz/resources/strings.dart';
import 'package:splizz/ui/widgets/dismissTile.dart';
import 'package:splizz/ui/widgets/transactionList.dart';

import 'support/detail_view_stub.dart';

void main() {
  final date = DateTime(2025, 6, 12);
  late DetailViewStub cubit;
  late TransactionListControllers controllers;
  late Item item;

  Transaction expense(
    String description, {
    String? payoffId,
    bool deleted = false,
  }) => Transaction(
    id: description,
    description: description,
    value: 20,
    date: date,
    memberId: 'alex',
    payoffId: payoffId,
    deleted: deleted,
  );

  setUp(() {
    cubit = DetailViewStub();
    controllers = TransactionListControllers();
    addTearDown(controllers.dispose);
    item = Item(
      name: 'Trip',
      members: [
        Member(id: 'alex', name: 'Alex', color: Colors.amber.toARGB32()),
      ],
    );
  });

  Future<void> showList(
    WidgetTester tester, {
    bool searching = false,
    String query = '',
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RepositoryProvider<DetailViewCubit>.value(
            value: cubit,
            child: Builder(
              builder: (context) => Column(
                children: [
                  TransactionList(
                    item: item,
                    context: context,
                    expansionControllers: controllers,
                    isSearching: searching,
                    query: query,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows empty history and no-match messages and refreshes', (
    tester,
  ) async {
    await showList(tester);
    expect(find.text(noTransactionsInList), findsOneWidget);
    await tester.fling(find.byType(ListView), const Offset(0, 350), 1000);
    await tester.pumpAndSettle();
    expect(cubit.refreshes, 1);
    await showList(tester, searching: true, query: 'dinner');
    expect(find.text(noMatchingTransactions), findsOneWidget);
  });

  testWidgets('shows newest expenses first and excludes settled children', (
    tester,
  ) async {
    item.history.addAll([
      expense('Breakfast', payoffId: 'settlement'),
      Transaction.payoff(id: 'settlement', timestamp: date),
      expense('Lunch'),
      expense('Dinner'),
    ]);
    await showList(tester);
    expect(find.byType(PayoffTile), findsOneWidget);
    expect(find.text('Breakfast'), findsNothing);
    expect(
      tester.getTopLeft(find.text('Dinner')).dy,
      lessThan(tester.getTopLeft(find.text('Lunch')).dy),
    );
  });

  testWidgets('search expands a settlement and shows only matching expenses', (
    tester,
  ) async {
    item.history.addAll([
      expense('Dinner at home', payoffId: 'settlement'),
      expense('Breakfast', payoffId: 'settlement'),
      Transaction.payoff(id: 'settlement', timestamp: date),
      expense('Dinner out'),
      expense('Lunch'),
    ]);
    await showList(tester, searching: true, query: 'dinner');
    expect(find.text('Dinner at home').hitTestable(), findsOneWidget);
    expect(find.text('Dinner out'), findsOneWidget);
    expect(find.text('Breakfast'), findsNothing);
    expect(find.text('Lunch'), findsNothing);
    await tester.tap(find.byType(PayoffTile));
    await tester.pumpAndSettle();
    expect(find.text('Dinner at home').hitTestable(), findsNothing);
    await tester.tap(find.byType(PayoffTile));
    await tester.pumpAndSettle();
    expect(find.text('Dinner at home').hitTestable(), findsOneWidget);

    await showList(tester, searching: true, query: 'payoff');
    expect(find.byType(PayoffTile), findsOneWidget);
    await tester.tap(find.byType(PayoffTile));
    await tester.pumpAndSettle();
    expect(find.text(noMatchingTransactions), findsOneWidget);
  });

  testWidgets(
    'swipe delete delegates the active expense and deleted rows have no actions',
    (tester) async {
      final lunch = expense('Lunch');
      item.history.addAll([expense('Dinner', deleted: true), lunch]);
      await showList(tester);
      expect(find.byType(DismissTile), findsOneWidget);

      await tester.drag(find.text('Lunch'), const Offset(-300, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.delete).hitTestable());
      await tester.pumpAndSettle();
      expect(cubit.deleted.single, same(lunch));

      await tester.tap(find.text('Dinner'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.edit).hitTestable(), findsNothing);
      final deletedAmount = find.descendant(
        of: find.byKey(const ValueKey('Dinner')),
        matching: find.text('20.00€'),
      );
      expect(
        tester.widget<Text>(deletedAmount).style?.decoration,
        TextDecoration.lineThrough,
      );
    },
  );

  test('keeps expansion controllers scoped to each row and search mode', () {
    expect(
      controllers.transaction('lunch'),
      same(controllers.transaction('lunch')),
    );
    expect(
      controllers.transaction('dinner'),
      isNot(same(controllers.transaction('lunch'))),
    );
    final expanded = controllers.payoff('payoff', initiallyExpanded: true);
    final collapsed = controllers.payoff('payoff', initiallyExpanded: false);
    expect(expanded.isExpanded, isTrue);
    expect(collapsed.isExpanded, isFalse);
    expanded.collapse();
    expect(
      controllers.payoff('payoff', initiallyExpanded: true),
      same(expanded),
    );
    expect(expanded.isExpanded, isFalse);
  });
}

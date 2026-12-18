import 'package:excel/excel.dart' as excel;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:splizz/bloc/detailview_bloc.dart';
import 'package:splizz/bloc/detailview_states.dart';
import 'package:splizz/models/item.model.dart';
import 'package:splizz/models/member.model.dart';
import 'package:splizz/models/operation.model.dart';
import 'package:splizz/models/transaction.model.dart';
import 'package:splizz/resources/strings.dart';
import 'package:splizz/ui/dialogs/payoffdialog.dart';
import 'package:splizz/ui/widgets/transactionPieChart.dart';

class _PayoffCubit extends Cubit<DetailViewState> implements DetailViewCubit {
  _PayoffCubit(super.initialState);

  final removals = <(Transaction, List<Transaction>?)>[];
  int confirmations = 0;
  int dismissals = 0;

  @override
  void changeWhatToShare(List<bool> options) {
    emit((state as DetailViewPayoffDialog).copyWith(whatToShare: options));
  }

  @override
  void addPayoff() => confirmations++;

  @override
  void dismissPayoffDialog() => dismissals++;

  @override
  Future<void> deleteTransaction(
    Transaction transaction, {
    List<Transaction>? payoffTransactions,
  }) async {
    removals.add((transaction, payoffTransactions));
  }

  @override
  void togglePieChart({bool? showPieChart}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

DateTime _date(int day) => DateTime.utc(2025, 6, day);

Item _trip({List<Transaction>? history}) => Item(
  name: 'Trip',
  members: [
    Member(id: 'alex', name: 'Alex', color: Colors.amber.toARGB32()),
    Member(id: 'sam', name: 'Sam', color: Colors.blue.toARGB32()),
    Member(id: 'taylor', name: 'Taylor', color: Colors.green.toARGB32()),
  ],
  history: history,
);

Transaction _expense(
  String label,
  int day, {
  bool deleted = false,
  String? payoffId,
}) => Transaction(
  description: label,
  value: 30,
  date: _date(day),
  timestamp: _date(day),
  deleted: deleted,
  memberId: 'alex',
  payoffId: payoffId,
  operations: [
    Operation(memberId: 'alex', value: 30),
    Operation(memberId: 'sam', value: -18),
    Operation(memberId: 'taylor', value: -12),
  ],
);

Transaction _payoff(String id, int day) =>
    Transaction.payoff(id: id, date: _date(day), timestamp: _date(day));

void main() {
  test('selects active expenses inside the settlement period', () async {
    final current = _payoff('current', 10);
    final previous = _payoff('previous', 5);
    final included = _expense('Dinner', 6);
    final dialog = PayoffDialog()
      ..item = _trip(
        history: [
          previous,
          _payoff('older', 2),
          _expense('Earlier expense', 4),
          _expense('At the prior boundary', 5),
          included,
          _expense('Deleted expense', 7, deleted: true),
          _expense('At the current boundary', 10),
          current,
          _expense('Later expense', 11),
        ],
      );

    expect(await dialog.getPayoffTransactions(current), [same(included)]);
    expect(await dialog.getPayoffTransactions(previous), [
      isA<Transaction>().having(
        (entry) => entry.description,
        'description',
        'Earlier expense',
      ),
    ]);
    expect(await dialog.getPayoffTransactions(_payoff('first', 1)), isEmpty);
  });

  test(
    'restores historical balances from all matching settlement operations',
    () {
      final payoff = _payoff('current', 10)
        ..addOperation(Operation(memberId: 'alex', value: -20))
        ..addOperation(Operation(memberId: 'alex', value: -10))
        ..addOperation(Operation(memberId: 'sam', value: 30));
      final live = _trip();
      live.members.first.balance = 5;
      final dialog = PayoffDialog()..item = Item.copyWith(item: live);

      dialog.setBalance(payoff);

      expect(dialog.item.members.map((member) => member.balance), [30, -30, 0]);
      expect(live.members.map((member) => member.balance), [5, 0, 0]);
    },
  );

  test(
    'exports readable Excel sheets with amounts, payer and participants',
    () async {
      final payoff = _payoff('current', 10);
      final trip = _trip(
        history: [
          _expense('Dinner', 8),
          _expense('Lunch', 9),
          _expense('Removed', 9, deleted: true),
        ],
      );
      final dialog = PayoffDialog()..item = trip;

      final basic = excel.Excel.decodeBytes(
        await dialog.exportTransactionTableToExcel(payoff),
      ).tables['Sheet1']!;
      final detailed = excel.Excel.decodeBytes(
        await dialog.exportTransactionTableToExcelImproved(payoff),
      ).tables['Sheet1']!;

      expect(basic.rows.first.map((cell) => cell?.value.toString()), [
        date,
        description,
        value,
        personWhoPayed,
        member,
      ]);
      expect(basic.rows.skip(1).map((row) => row[1]?.value.toString()), [
        'Dinner',
        'Lunch',
      ]);
      expect(num.parse(basic.rows[1][2]!.value.toString()), 30);
      expect(basic.rows[1][3]?.value.toString(), 'Alex');
      expect(basic.rows[1][4]?.value.toString(), 'Sam, Taylor');

      expect(detailed.rows.first.map((cell) => cell?.value.toString()), [
        date,
        description,
        value,
        personWhoPayed,
        'Alex',
        'Sam',
        'Taylor',
      ]);
      expect(
        detailed.rows[1]
            .skip(4)
            .map((cell) => num.parse(cell!.value.toString())),
        [0, -18, -12],
      );
      expect(detailed.rows.last.first?.value.toString(), 'Total');
      expect(
        detailed.rows.last[2]?.value,
        const excel.FormulaCellValue('SUM(C2:C3)'),
      );
    },
  );

  test('an empty payoff workbook has zero totals', () async {
    final dialog = PayoffDialog()..item = _trip();
    final workbook = excel.Excel.decodeBytes(
      await dialog.exportTransactionTableToExcelImproved(_payoff('empty', 10)),
    );
    final totals = workbook.tables['Sheet1']!.rows.last;
    expect(totals.first?.value.toString(), 'Total');
    for (final index in [2, 4, 5, 6]) {
      expect(totals[index]?.value, const excel.IntCellValue(0));
    }
  });

  Future<void> openDialog(WidgetTester tester, _PayoffCubit cubit) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1050);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final dialog = PayoffDialog();
    addTearDown(() {
      for (final controller in dialog.exController) {
        controller.dispose();
      }
    });
    addTearDown(cubit.close);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => BlocProvider<DetailViewCubit>.value(
                  value: cubit,
                  child: dialog,
                ),
              ),
              child: const Text('Open payoff'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open payoff'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'previews current payments without changing balances and confirms once',
    (tester) async {
      final item = _trip();
      item.members[0].balance = 30;
      item.members[1].balance = -18;
      item.members[2].balance = -12;
      final cubit = _PayoffCubit(DetailViewPayoffDialog(item: item));
      await openDialog(tester, cubit);

      expect(find.text('Alex'), findsNWidgets(2));
      expect(find.text('Sam'), findsOneWidget);
      expect(find.text('Taylor'), findsOneWidget);
      expect(find.text('18.00€'), findsNWidgets(2));
      expect(find.text('12.00€'), findsNWidgets(2));
      expect(find.byIcon(Icons.delete), findsNothing);
      expect(item.members.map((member) => member.balance), [30, -18, -12]);
      expect(item.history, isEmpty);

      await tester.tap(find.text(dialogOk));
      await tester.pumpAndSettle();
      expect(cubit.confirmations, 1);
      expect(cubit.dismissals, 0);
      expect(find.byType(PayoffDialog), findsNothing);
    },
  );

  testWidgets('share format selection preserves the other checkboxes', (
    tester,
  ) async {
    final cubit = _PayoffCubit(DetailViewPayoffDialog(item: _trip()));
    await openDialog(tester, cubit);
    await tester.tap(find.byIcon(Icons.share));
    await tester.pumpAndSettle();
    expect(find.text(shareSelectionDialogTitle), findsOneWidget);

    for (final (label, expected) in [
      (shareSelectionDialogCheckbox2, [true, true, false]),
      (shareSelectionDialogCheckbox3, [true, true, true]),
      (shareSelectionDialogCheckbox1, [false, true, true]),
    ]) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect((cubit.state as DetailViewPayoffDialog).whatToShare, expected);
    }
    await tester.tap(find.text(dialogCancel).last);
    await tester.pumpAndSettle();
    expect(find.byType(PayoffDialog), findsOneWidget);
  });

  testWidgets(
    'history shows linked expenses and confirms undo with their records',
    (tester) async {
      final payoff = _payoff('current', 10)
        ..addOperation(Operation(memberId: 'alex', value: -30))
        ..addOperation(Operation(memberId: 'sam', value: 18))
        ..addOperation(Operation(memberId: 'taylor', value: 12));
      final dinner = _expense('Dinner', 8, payoffId: payoff.id);
      final removed = _expense(
        'Deleted lunch',
        9,
        deleted: true,
        payoffId: payoff.id,
      );
      final item = _trip(
        history: [dinner, removed, payoff, _expense('Unsettled', 11)],
      );
      final cubit = _PayoffCubit(
        DetailViewPayoffDialog(item: item, past: true, payoffId: payoff.id),
      );
      await openDialog(tester, cubit);

      expect(find.text('Unsettled'), findsNothing);
      expect(find.text('Dinner'), findsOneWidget);
      expect(find.text('Deleted lunch'), findsOneWidget);
      final deletedAmount = find.descendant(
        of: find.byKey(ValueKey(removed.id)),
        matching: find.text('30.00€'),
      );
      expect(
        tester.widget<Text>(deletedAmount).style?.decoration,
        TextDecoration.lineThrough,
      );

      await tester.tap(find.text('Dinner'));
      await tester.pumpAndSettle();
      expect(find.byType(TransactionPieChart).hitTestable(), findsOneWidget);
      await tester.tap(find.text('Deleted lunch'));
      await tester.pumpAndSettle();
      expect(find.byType(TransactionPieChart).hitTestable(), findsOneWidget);
      expect(
        tester
            .widget<ExpansionTile>(find.byKey(ValueKey(dinner.id)))
            .controller
            ?.isExpanded,
        isFalse,
      );

      await tester.tap(find.byIcon(Icons.delete));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(cubit.removals, isEmpty);
      expect(find.byType(PayoffDialog), findsOneWidget);

      await tester.tap(find.byIcon(Icons.delete));
      await tester.pumpAndSettle();
      await tester.tap(find.text(dialogCancel));
      await tester.pumpAndSettle();
      expect(cubit.removals, isEmpty);
      expect(find.byType(PayoffDialog), findsOneWidget);

      await tester.tap(find.byIcon(Icons.delete));
      await tester.pumpAndSettle();
      await tester.tap(find.text(dialogOk));
      await tester.pumpAndSettle();
      expect(cubit.removals.single.$1, same(payoff));
      expect(cubit.removals.single.$2?.map((entry) => entry.id), [
        dinner.id,
        removed.id,
      ]);
      expect(find.byType(PayoffDialog), findsNothing);
    },
  );
}

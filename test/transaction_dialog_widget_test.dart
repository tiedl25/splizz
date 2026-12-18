import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:splizz/bloc/transactionDialog_bloc.dart';
import 'package:splizz/bloc/transactionDialog_states.dart';
import 'package:splizz/models/item.model.dart';
import 'package:splizz/models/member.model.dart';
import 'package:splizz/resources/strings.dart';
import 'package:splizz/ui/dialogs/transactiondialog.dart';
import 'package:splizz/ui/widgets/circularSlider.dart';

import 'support/detail_view_stub.dart';

void main() {
  for (final expanded in [false, true]) {
    testWidgets(
      'expense actions stay reachable above the keyboard (expanded: $expanded)',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 720);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetViewInsets);
        final item = Item(
          name: 'Group with a long name for the expense editor',
          members: [
            Member(
              id: 'alex',
              name: 'Alexandria Fernández de la Cruz',
              color: Colors.amber.toARGB32(),
            ),
            Member(id: 'sam', name: 'Sam', color: Colors.blue.toARGB32()),
          ],
        );
        final cubit = TransactionDialogCubit(DetailViewStub(), item);
        final state = cubit.state as TransactionDialogLoaded;
        addTearDown(state.descriptionController.dispose);
        addTearDown(state.currencyController.dispose);
        addTearDown(cubit.close);
        bool? result;
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.4)),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    result = await showDialog<bool>(
                      context: context,
                      useSafeArea: false,
                      builder: (_) => SafeArea(
                        bottom: false,
                        child: BlocProvider.value(
                          value: cubit,
                          child: const TransactionDialog(),
                        ),
                      ),
                    );
                  },
                  child: const Text('Open editor'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open editor'));
        await tester.pumpAndSettle();
        if (expanded) {
          await tester.tap(find.byIcon(Icons.unfold_more));
          await tester.pumpAndSettle();
        }
        await tester.showKeyboard(find.byType(TextField).first);
        const keyboardHeight = 320.0;
        tester.view.viewInsets = const FakeViewPadding(bottom: keyboardHeight);
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isTrue);

        final add = find.text(dialogAdd);
        final cancel = find.text(dialogCancel);
        await tester.ensureVisible(add);
        await tester.pumpAndSettle();
        for (final action in [add, cancel]) {
          expect(action.hitTestable(), findsOneWidget);
          expect(
            tester.getRect(action).bottom,
            lessThanOrEqualTo(tester.view.physicalSize.height - keyboardHeight),
          );
        }
        await tester.tap(add);
        await tester.pumpAndSettle();
        expect(find.text(enterDescription), findsOneWidget);
        await tester.pump(const Duration(seconds: 3));
        await tester.tap(cancel);
        await tester.pumpAndSettle();
        expect(result, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'form shows validation and preserves input when split controls open',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(440, 640);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final item = Item(
        name: 'Trip',
        members: [
          Member(id: 'alex', name: 'Alex', color: Colors.amber.toARGB32()),
          Member(id: 'sam', name: 'Sam', color: Colors.blue.toARGB32()),
        ],
      );
      final cubit = TransactionDialogCubit(DetailViewStub(), item);
      final state = cubit.state as TransactionDialogLoaded;
      addTearDown(state.descriptionController.dispose);
      addTearDown(state.currencyController.dispose);
      addTearDown(cubit.close);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BlocProvider.value(
              value: cubit,
              child: const TransactionDialog(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(transactionDialogAddTitle), findsOneWidget);
      final dateBar = find.byType(DateBar);
      final customDateButton = find
          .descendant(of: dateBar, matching: find.byType(TextButton))
          .last;
      final originalDate = (cubit.state as TransactionDialogLoaded).date[2];
      final selectedDate = DateUtils.dateOnly(
        DateTime.now().subtract(const Duration(days: 7)),
      );
      await tester.ensureVisible(customDateButton);
      tester.widget<TextButton>(customDateButton).onPressed!();
      await tester.pumpAndSettle();
      tester
          .widget<CalendarDatePicker>(find.byType(CalendarDatePicker))
          .onDateChanged(selectedDate);
      await tester.tap(find.text(dialogCancel).hitTestable());
      await tester.pumpAndSettle();
      expect((cubit.state as TransactionDialogLoaded).date[2], originalDate);
      tester.widget<TextButton>(customDateButton).onPressed!();
      await tester.pumpAndSettle();
      tester
          .widget<CalendarDatePicker>(find.byType(CalendarDatePicker))
          .onDateChanged(selectedDate);
      await tester.tap(find.text(dialogOk).hitTestable());
      await tester.pumpAndSettle();
      expect((cubit.state as TransactionDialogLoaded).date[2], selectedDate);

      await tester.tap(find.text(dialogAdd));
      await tester.pumpAndSettle();
      expect(find.text(enterDescription), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, 'Dinner');
      final payer = find.descendant(
        of: find.byType(PayerBar),
        matching: find.text('Alex'),
      );
      await tester.tap(payer);
      expect((cubit.state as TransactionDialogLoaded).selection, 0);
      cubit.updateTransactionValue('20,00');
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.unfold_more));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(find.byType(ExtendedContent), findsOneWidget);
      expect(find.text('Dinner'), findsOneWidget);
      cubit.updateTransactionValue('24,00');
      await tester.pumpAndSettle();

      final slider = find.byType(CircularSlider);
      await tester.ensureVisible(slider);
      await tester.pumpAndSettle();
      final center = tester.getCenter(slider);
      final gesture = await tester.startGesture(
        center + const Offset(-85, -30),
      );
      await gesture.moveTo(center + const Offset(-85, 0));
      await gesture.moveTo(center + const Offset(-85, 16));
      await gesture.up();
      await tester.pumpAndSettle();
      final split = (cubit.state as TransactionDialogLoaded).involvedMembers;
      final firstShare = split.first['balance'] as double;
      expect(firstShare, greaterThan(0));
      expect(firstShare, isNot(12));
      expect(
        firstShare + (split.last['balance'] as double),
        closeTo(24, 0.001),
      );

      await tester.tap(find.byIcon(Icons.question_mark));
      await tester.pump();
      expect(find.text(selectPayingPerson), findsOneWidget);
      expect(find.text(transactionDialogHelpMembers), findsOneWidget);
      expect(find.text(transactionDialogHelpCircularSlider), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));

      final zoom = find.byType(Switch);
      await tester.ensureVisible(zoom);
      await tester.tap(zoom);
      await tester.pumpAndSettle();
      final adjustment = find.byType(VerticalSlider);
      tester.widget<VerticalSlider>(adjustment).onChanged!(3.0);
      await tester.pump();
      expect((cubit.state as TransactionDialogLoaded).zoomEnabled, isTrue);
      await tester.tap(zoom);
      await tester.pumpAndSettle();
      tester.widget<VerticalSlider>(adjustment).onChanged!(3.0);
      await tester.pump();
      expect((cubit.state as TransactionDialogLoaded).zoomEnabled, isFalse);

      cubit.updateTransactionValue('0,00');
      await tester.pumpAndSettle();
      final addExpense = find.text(dialogAdd).hitTestable();
      await tester.ensureVisible(find.text(dialogAdd));
      await tester.tap(addExpense);
      await tester.pumpAndSettle();
      expect(find.text(transactionCannotBeZero), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));

      await tester.tap(find.byIcon(Icons.unfold_less));
      await tester.pumpAndSettle();
      expect(find.byType(CollapsedContent), findsOneWidget);
      expect(find.text('Dinner'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(find.text(enterDescription), findsNothing);
    },
  );
}

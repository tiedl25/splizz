import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:splizz/bloc/transactionDialog_bloc.dart';
import 'package:splizz/bloc/transactionDialog_states.dart';
import 'package:splizz/models/item.model.dart';
import 'package:splizz/models/member.model.dart';
import 'package:splizz/models/operation.model.dart';
import 'package:splizz/models/transaction.model.dart';
import 'package:splizz/resources/strings.dart';

import 'support/detail_view_stub.dart';

void main() {
  late DetailViewStub detail;
  late Item item;
  late TransactionDialogCubit cubit;

  TransactionDialogLoaded loaded() => cubit.state as TransactionDialogLoaded;

  setUp(() {
    detail = DetailViewStub();
    item = Item(
      name: 'Trip',
      members: [
        Member(id: 'alex', name: 'Alex', color: 1),
        Member(id: 'sam', name: 'Sam', color: 2),
        Member(id: 'inactive', name: 'Inactive', color: 3, active: false),
        Member(id: 'deleted', name: 'Deleted', color: 4, deleted: true),
      ],
    );
    cubit = TransactionDialogCubit(detail, item);
    final state = loaded();
    addTearDown(state.descriptionController.dispose);
    addTearDown(state.currencyController.dispose);
    addTearDown(cubit.close);
  });

  test('defaults to active members and splits a negative amount', () {
    expect(loaded().memberSelection, [true, true, false]);
    cubit.changePayer(1);
    cubit.selectMember(0);
    cubit.selectMember(2);
    cubit.updateTransactionValue('-25,50');

    expect(loaded().selection, 1);
    expect(loaded().sum, -25.5);
    expect(loaded().involvedMembers.map((member) => member['id']), [
      'sam',
      'inactive',
    ]);
    expect(loaded().involvedMembers.map((member) => member['balance']), [
      -12.75,
      -12.75,
    ]);
  });

  test(
    'validates description, amount, payer and participants in order',
    () async {
      final snackbars = cubit.stream
          .where((state) => state is TransactionDialogShowSnackBar)
          .cast<TransactionDialogShowSnackBar>()
          .map((state) => state.message)
          .take(4)
          .toList();

      expect((await cubit.addTransaction()).message, enterDescription);
      loaded().descriptionController.text = 'Dinner';
      expect((await cubit.addTransaction()).message, transactionCannotBeZero);
      cubit.updateTransactionValue('10,00');
      expect((await cubit.addTransaction()).message, selectPayer);
      cubit.changePayer(0);
      cubit.selectMember(0);
      cubit.selectMember(1);
      expect((await cubit.addTransaction()).message, selectMin1Member);
      expect(await snackbars, [
        enterDescription,
        transactionCannotBeZero,
        selectPayer,
        selectMin1Member,
      ]);
      expect(item.history, isEmpty);
    },
  );

  test('recognizes date shortcuts and keeps a custom date', () {
    final now = DateTime.now();
    cubit.setDate(now);
    expect(loaded().dateSelection, 0);
    cubit.changeDay(1);
    expect(loaded().dateSelection, 1);
    final yesterday = now.subtract(const Duration(days: 1));
    expect((loaded().date[2] as DateTime).day, yesterday.day);
    cubit.setDate(yesterday);
    expect(loaded().dateSelection, 1);
    final customDate = DateTime(2000, 1, 15);
    cubit.setDate(customDate);
    cubit.setDate(null);
    cubit.closeDateSelection();
    expect(loaded().dateSelection, 2);
    expect(loaded().date[2], customDate);
  });

  test('expands split controls and updates angular steps and zoom', () async {
    cubit.toggleCurrency();
    expect(loaded().currency, isTrue);
    cubit.updateTransactionValue('20,00');
    final expanding = cubit.showMore();
    expect(loaded().scale, 0.9);
    await expanding;
    expect(loaded().extend, isTrue);
    expect(loaded().scale, 1);
    expect(loaded().involvedMembers.map((member) => member['angle']), [
      pi,
      2 * pi,
    ]);

    cubit.changeCircularStepsize(1, 5);
    expect(loaded().euros, 1);
    expect(loaded().sliderIndex, 5);
    cubit.toggleZoom(true);
    expect(loaded().sliderIndex, pi);
    cubit.granularUpdateCircularSliderPosition(pi / 2);
    expect(loaded().involvedMembers.first['angle'], pi / 2);
    cubit.toggleZoom(false);
    expect(loaded().zoomEnabled, isFalse);

    cubit.selectMember(1);
    cubit.updateCircularSlider();
    expect(loaded().involvedMembers, isEmpty);
    cubit.showLess();
    expect(loaded().extend, isFalse);
  });

  testWidgets(
    'dragging a split snaps to the currency step and conserves the total',
    (tester) async {
      cubit.updateTransactionValue('40,00');
      final expand = cubit.showMore();
      await tester.pump(const Duration(milliseconds: 300));
      await expand;
      cubit.changeCircularStepsize(1, 0);
      cubit.toggleZoom(true);
      const target = Key('split target');
      await tester.pumpWidget(
        const Center(child: SizedBox(key: target, width: 100, height: 100)),
      );
      final box = tester.renderObject<RenderBox>(find.byKey(target));
      final center = tester.getCenter(find.byKey(target));

      void dragTo(double angle) {
        cubit.updateCircularSliderPositionStepwise(
          DragUpdateDetails(
            globalPosition: center + Offset(cos(angle), sin(angle)) * 40,
          ),
          box,
        );
      }

      dragTo(pi - 0.18);
      expect(loaded().lastChangedMemberIndex, 0);
      expect(loaded().sliderIndex, closeTo(19 * pi / 20, 1e-10));
      expect(loaded().involvedMembers.map((member) => member['balance']), [
        19,
        21,
      ]);
      dragTo(pi / 2);
      expect(loaded().involvedMembers.map((member) => member['balance']), [
        19,
        21,
      ]);
    },
  );

  for (final (label, angles, destination) in [
    ('clockwise', [pi, pi + 0.12, 2 * pi], pi + 0.08),
    ('clockwise across zero', [0.255, pi, 2 * pi - 0.035], 2 * pi - 0.002),
    ('counterclockwise', [pi - 0.18, pi + 0.10, 2 * pi], pi + 0.09),
    ('counterclockwise across zero', [0.12, pi, 2 * pi - 0.10], 0.03),
  ]) {
    testWidgets('split handles do not cross a nearby neighbor $label', (
      tester,
    ) async {
      cubit.selectMember(2);
      cubit.updateTransactionValue('40,00');
      final expand = cubit.showMore();
      await tester.pump(const Duration(milliseconds: 300));
      await expand;
      cubit.changeCircularStepsize(1, 0);
      final initial = loaded().involvedMembers;
      for (var index = 0; index < angles.length; index++) {
        initial[index]['angle'] = angles[index];
      }
      const target = Key('split target');
      await tester.pumpWidget(
        const Center(child: SizedBox(key: target, width: 100, height: 100)),
      );
      final box = tester.renderObject<RenderBox>(find.byKey(target));
      final center = tester.getCenter(find.byKey(target));
      cubit.updateCircularSliderPositionStepwise(
        DragUpdateDetails(
          globalPosition:
              center + Offset(cos(destination), sin(destination)) * 40,
        ),
        box,
      );

      final split = loaded().involvedMembers;
      expect(split.map((member) => member['angle']), angles);
      expect(
        split
            .map((member) => member['balance'] as double)
            .reduce((a, b) => a + b),
        closeTo(40, 0.001),
      );
      expect(
        split.every((member) => (member['balance'] as double) >= 0),
        isTrue,
      );
    });
  }

  testWidgets('split help closes after its display interval', (tester) async {
    final completion = cubit.toggleHelp();
    expect(loaded().help, isTrue);
    await tester.pump(const Duration(seconds: 3));
    await completion;
    expect(loaded().help, isFalse);
  });

  test(
    'edit initializes payer, description, date and existing unequal shares',
    () async {
      final date = DateTime(2020, 6, 14);
      final editableItem = Item(
        name: 'Trip',
        members: item.members.take(3).toList(),
      );
      final transaction = Transaction(
        description: 'Dinner',
        value: 30,
        date: date,
        memberId: 'sam',
        operations: [
          Operation(memberId: 'sam', value: 30),
          Operation(memberId: 'alex', value: -10),
          Operation(memberId: 'sam', value: -20),
        ],
      );
      final editor = TransactionDialogCubit.edit(
        detail,
        editableItem,
        transaction,
      );
      final state = editor.state as TransactionDialogEdit;
      addTearDown(state.descriptionController.dispose);
      addTearDown(state.currencyController.dispose);
      addTearDown(editor.close);
      expect(state.descriptionController.text, 'Dinner');
      expect(state.selection, 1);
      expect(state.date[2], date);
      expect(state.sum, 30);
      expect(state.memberSelection, [true, true, false]);
      expect(state.involvedMembers.map((member) => member['balance']), [
        10,
        20,
      ]);

      state.descriptionController.clear();
      expect((await editor.editTransaction()).message, enterDescription);
      state.descriptionController.text = 'Dinner';
      editor.updateTransactionValue('0,00');
      expect((await editor.editTransaction()).message, transactionCannotBeZero);
      editor.updateTransactionValue('30,00');
      editor.changePayer(-1);
      expect((await editor.editTransaction()).message, selectPayer);
      editor.changePayer(1);
      editor.selectMember(0);
      editor.selectMember(1);
      expect((await editor.editTransaction()).message, selectMin1Member);
      expect(transaction.operations.map((operation) => operation.value), [
        30,
        -10,
        -20,
      ]);
    },
  );
}

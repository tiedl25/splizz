import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:splizz/resources/strings.dart';
import 'package:splizz/ui/widgets/customDialog.dart';
import 'package:splizz/ui/widgets/uiModels.dart';

void main() {
  for (final confirm in [true, false]) {
    testWidgets(
      'dialog returns the result and calls the callback for confirm=$confirm',
      (tester) async {
        final callbacks = <String>[];
        Object? result;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    result = await showDialog<Object>(
                      context: context,
                      builder: (_) => CustomDialog(
                        title: 'Remove expense?',
                        content: const Text('Dinner'),
                        returnValue: 'removed',
                        onConfirmed: () => callbacks.add('confirmed'),
                        onDismissed: () => callbacks.add('dismissed'),
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        expect(find.text('Remove expense?'), findsOneWidget);
        await tester.tap(find.text(confirm ? dialogOk : dialogCancel));
        await tester.pumpAndSettle();
        expect(callbacks, [confirm ? 'confirmed' : 'dismissed']);
        expect(result, confirm ? 'removed' : false);
        expect(find.byType(CustomDialog), findsNothing);
      },
    );
  }

  testWidgets('overlay message disappears after its configured interval', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (current) {
              context = current;
              return const SizedBox();
            },
          ),
        ),
      ),
    );

    showOverlayMessage(
      context: context,
      message: 'Saved',
      duration: const Duration(seconds: 1),
      textColor: Colors.yellow,
    );
    await tester.pump();
    expect(tester.widget<Text>(find.text('Saved')).style?.color, Colors.yellow);
    await tester.pump(const Duration(milliseconds: 999));
    expect(find.text('Saved'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.text('Saved'), findsNothing);
  });

  testWidgets('loading overlay stays visible until the work completes', (
    tester,
  ) async {
    final work = Completer<void>();
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (current) {
              context = current;
              return const SizedBox();
            },
          ),
        ),
      ),
    );

    final loading = showLoadingEntry(
      context: context,
      onWait: () => work.future,
    );
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    work.complete();
    await loading;
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });
}

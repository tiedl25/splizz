import 'package:flutter/material.dart';
import 'package:patrol/patrol.dart';
import 'package:splizz/resources/strings.dart';

import 'fixture.dart';

void main() {
  patrolTest('cancels the share sheet and then delivers all payoff exports', (
    $,
  ) async {
    await openFixture($, 'Device share group', withPayoff: true);
    const shareSheet = AndroidSelector(
      applicationPackage: 'com.android.intentresolver',
    );

    Future<void> openShareSheet() async {
      await $(payoffDialogTitle).tap();
      await $(Icons.share).last.tap();
      await $(shareSelectionDialogCheckbox2).tap();
      await $(shareSelectionDialogCheckbox3).tap();
      await $(dialogOk).tap(settlePolicy: SettlePolicy.noSettle);
      await $.platform.android.waitUntilVisible(shareSheet);
    }

    await openShareSheet();
    await $.platform.android.pressBack();
    await $.platform.android.waitUntilVisible(
      const AndroidSelector(applicationPackage: 'de.tmc.splizz.devicecheck'),
    );
    await $.pumpAndSettle();
    await openShareSheet();
    // Android ranks the test receiver below the first row of targets.
    await $.platform.android.swipe(
      from: const Offset(0.5, 0.87),
      to: const Offset(0.5, 0.28),
      steps: 35,
    );
    await $.platform.android.tap(
      AndroidSelector(text: 'Splizz Test Receiver'),
      timeout: const Duration(seconds: 20),
    );
    await $.platform.android.waitUntilVisible(
      AndroidSelector(text: 'Verified two PNGs and the Excel workbook'),
      timeout: const Duration(seconds: 10),
    );
  });
}

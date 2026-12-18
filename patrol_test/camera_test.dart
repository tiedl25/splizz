import 'package:flutter/material.dart';
import 'package:patrol/patrol.dart';
import 'package:splizz/ui/widgets/imageSelection.dart';

import 'fixture.dart';

void main() {
  patrolTest('captures, crops and saves an Android camera photo', ($) async {
    final item = await openFixture($, 'Device camera group');
    await $(Icons.edit).tap();
    await $(ImageSelection)
        .$(Icons.camera_alt)
        .tap(settlePolicy: SettlePolicy.noSettle);

    final android = $.platform.android;
    if (await android.isPermissionDialogVisible(
      timeout: const Duration(seconds: 2),
    )) {
      await android.allowPermission();
    }
    await android.takeCameraPhoto(timeout: const Duration(seconds: 20));
    await android.tap(
      const AndroidSelector(
        resourceName: 'de.tmc.splizz.devicecheck:id/menu_crop',
      ),
    );
    await saveCroppedCover($, item);
  });
}

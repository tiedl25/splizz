import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';
import 'package:splizz/ui/widgets/imageSelection.dart';

import 'fixture.dart';

void main() {
  patrolTest(
    'returns from a cancelled Android camera and saves a photo on retry',
    ($) async {
      final item = await openFixture($, 'Device camera group');
      await $(Icons.edit).tap();
      final android = $.platform.android;
      final cameraButton = $(ImageSelection).$(Icons.camera_alt);
      await cameraButton.tap(settlePolicy: SettlePolicy.noSettle);
      if (await android.isPermissionDialogVisible(
        timeout: const Duration(seconds: 2),
      )) {
        await android.denyPermission();
      } else {
        await android.waitUntilVisible(
          const AndroidSelector(
            resourceName: 'com.android.camera2:id/shutter_button',
          ),
          timeout: const Duration(seconds: 20),
        );
        await android.pressBack();
      }
      await cameraButton.waitUntilVisible();
      expect(
        $.tester.widget<ImageSelection>($(ImageSelection)).state.imageFile,
        orderedEquals(item.image!),
      );

      await cameraButton.tap(settlePolicy: SettlePolicy.noSettle);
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
    },
  );
}

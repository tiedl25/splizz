import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';
import 'package:splizz/ui/widgets/imageSelection.dart';

import 'fixture.dart';

void main() {
  patrolTest('selects and saves a photo through Android', ($) async {
    final item = await openFixture($, 'Device photo group');
    await $(Icons.edit).tap();
    final editor = $(ImageSelection);
    final galleryButton = editor.$(Icons.image);
    await galleryButton.tap(settlePolicy: SettlePolicy.noSettle);
    await $.platform.android.waitUntilVisible(AndroidSelector(text: 'Albums'));
    await $.platform.android.pressBack();
    await $.pumpAndSettle();
    expect(
      $.tester.widget<ImageSelection>(editor).state.imageFile,
      orderedEquals(item.image!),
    );
    await galleryButton.tap(settlePolicy: SettlePolicy.noSettle);

    await $.platform.android.tap(
      AndroidSelector(text: 'Albums'),
      timeout: const Duration(seconds: 15),
    );
    await $.platform.android.tap(AndroidSelector(text: 'Downloads'));
    await $.platform.android.tap(
      AndroidSelector(contentDescriptionContains: 'Photo'),
    );
    await $.platform.android.tap(
      AndroidSelector(resourceName: 'de.tmc.splizz.devicecheck:id/menu_crop'),
    );

    await saveCroppedCover($, item);
  });
}

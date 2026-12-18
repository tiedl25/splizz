import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:image_picker/image_picker.dart';
import 'package:splizz/resources/strings.dart';
import 'package:splizz/ui/widgets/imageSelection.dart';

void main() {
  const picker = MethodChannel('plugins.flutter.io/image_picker');
  const cropper = MethodChannel('plugins.hunghd.vn/image_cropper');

  testWidgets('camera denial leaves the editor controls usable', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    var cropAttempts = 0;
    messenger.setMockMethodCallHandler(picker, (call) async {
      throw PlatformException(code: 'camera_access_denied');
    });
    messenger.setMockMethodCallHandler(cropper, (call) async {
      cropAttempts++;
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(picker, null);
      messenger.setMockMethodCallHandler(cropper, null);
    });
    final results = <CroppedFile?>[];
    var saved = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                TextButton(
                  onPressed: () => imagePickCropper(
                    ImageSource.camera,
                    context,
                    results.add,
                  ),
                  child: const Text('Open camera'),
                ),
                TextButton(
                  onPressed: () => saved = true,
                  child: const Text('Save group'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open camera'));
    await tester.pumpAndSettle();
    expect(find.text(cameraAccessUnavailable), findsOneWidget);
    expect(cropAttempts, 0);
    expect(results, isEmpty);
    await tester.tap(find.text('Save group'));
    expect(saved, isTrue);
    expect(tester.takeException(), isNull);
  });

  for (final (source, pick, crop) in [
    (ImageSource.gallery, false, false),
    (ImageSource.gallery, true, false),
    (ImageSource.camera, true, true),
  ]) {
    testWidgets('${source.name} picker result $pick and crop result $crop', (
      tester,
    ) async {
      final imagePath = File('images/image_1.jpg').absolute.path;
      const croppedPath = '/cropped-cover.jpg';
      final messenger = tester.binding.defaultBinaryMessenger;
      final pickCalls = <MethodCall>[];
      final cropCalls = <MethodCall>[];
      messenger.setMockMethodCallHandler(picker, (call) async {
        pickCalls.add(call);
        return pick ? imagePath : null;
      });
      messenger.setMockMethodCallHandler(cropper, (call) async {
        cropCalls.add(call);
        return crop ? croppedPath : null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(picker, null);
        messenger.setMockMethodCallHandler(cropper, null);
      });
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: Text('Image selection'))),
      );
      final results = <CroppedFile?>[];
      final context = tester.element(find.text('Image selection'));

      await tester.runAsync(
        () => imagePickCropper(
          source,
          context,
          results.add,
          isDarkTheme: source == ImageSource.camera,
        ),
      );

      expect(pickCalls.single.method, 'pickImage');
      expect(pickCalls.single.arguments, containsPair('source', source.index));
      if (!pick) {
        expect(cropCalls, isEmpty);
        expect(results, isEmpty);
        return;
      }
      expect(cropCalls.single.method, 'cropImage');
      expect(
        cropCalls.single.arguments,
        containsPair('source_path', imagePath),
      );
      expect(cropCalls.single.arguments, containsPair('ratio_x', 2.2));
      expect(cropCalls.single.arguments, containsPair('ratio_y', 1.0));
      expect(results.single?.path, crop ? croppedPath : null);
    });
  }
}

import 'package:flutter/foundation.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:image_picker/image_picker.dart';
import 'package:splizz/bloc/detailview_states.dart';
import 'package:splizz/resources/strings.dart';

Future<void> imagePickCropper(imageSource, context, Function(CroppedFile?) onImageCropped, {bool isDarkTheme = false}) async {
  final picker = ImagePicker();
  final XFile? imageFilePath;
  try {
    imageFilePath = await picker.pickImage(source: imageSource);
  } on PlatformException catch (error) {
    if (imageSource != ImageSource.camera ||
        (error.code != 'camera_access_denied' &&
            error.code != 'camera_access_restricted')) {
      rethrow;
    }
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text(cameraAccessUnavailable)),
      );
    }
    return;
  }
  if (imageFilePath == null || !context.mounted) return;

  final croppedImage = await ImageCropper().cropImage(
    sourcePath: imageFilePath.path,
    aspectRatio: const CropAspectRatio(ratioX: 2.2, ratioY: 1),
    uiSettings: [
      if (kIsWeb) WebUiSettings(context: context),
      AndroidUiSettings(
        toolbarTitle: imageCropperTitle,
        toolbarColor: Theme.of(context).colorScheme.surface,
        toolbarWidgetColor: isDarkTheme ? Colors.white : Colors.black,
        statusBarColor: Theme.of(context).colorScheme.surface,
        dimmedLayerColor: Colors.transparent,
        backgroundColor: Theme.of(context).colorScheme.surface),
      IOSUiSettings(
        title: imageCropperTitle,
      ),
    ],
  );

  onImageCropped(croppedImage);
}

class ImageSelection extends StatelessWidget {
  const ImageSelection({
    super.key,
    required this.themeMode,
    required this.state,
    required this.context,
    required this.onImageSelected,
  });

  final dynamic themeMode;
  final DetailViewEditMode state;
  final BuildContext context;
  final Function(CroppedFile?) onImageSelected;

  @override
  Widget build(BuildContext context) {

    Uint8List? imageFile = state.imageFile ?? state.item.image;

    bool isDarkTheme = themeMode == ThemeMode.system
      ? MediaQuery.of(context).platformBrightness == Brightness.dark
      : themeMode == ThemeMode.dark;

    return Container(
        width: MediaQuery.of(context).size.width,
        height: MediaQuery.of(context).size.width / 2.2,
        decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainer,
            image: imageFile == null
                ? null
                : DecorationImage(image: MemoryImage(imageFile), fit: BoxFit.fill)),
        child: Padding(
          padding: const EdgeInsets.only(top: 100),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              Semantics(
                button: true,
                label: 'Take a photo',
                child: GestureDetector(
                  onTap: () => imagePickCropper(
                    ImageSource.camera,
                    context,
                    onImageSelected,
                    isDarkTheme: isDarkTheme,
                  ),
                  child: const Icon(
                    Icons.camera_alt,
                    color: Colors.black54,
                    size: 50,
                  ),
                ),
              ),
              Semantics(
                button: true,
                label: 'Choose a photo',
                child: GestureDetector(
                  onTap: () => imagePickCropper(
                    ImageSource.gallery,
                    context,
                    onImageSelected,
                    isDarkTheme: isDarkTheme,
                  ),
                  child: const Icon(
                    Icons.image,
                    color: Colors.black54,
                    size: 50,
                  ),
                ),
              ),
            ],
          ),
        ));
  }
}

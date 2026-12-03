import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_colors.dart';
import '../../domain/loan_models.dart';

/// How a document photo may be cropped. A signature is held to a strict 3:1 strip with no ratio picker;
/// every other document is cropped freely, with the usual presets on offer.
class CropSpec {
  const CropSpec._({required this.title, required this.locked, this.aspectRatio});

  factory CropSpec.forKind(DocKind kind) => kind == DocKind.signature
      ? const CropSpec._(title: 'Crop signature', locked: true, aspectRatio: CropAspectRatio(ratioX: 3, ratioY: 1))
      : const CropSpec._(title: 'Crop document', locked: false);

  static const maxSide = 1600;
  static const quality = 85;

  final String title;

  /// The ratio is fixed and the ratio picker is hidden.
  final bool locked;
  final CropAspectRatio? aspectRatio;
}

/// Crops a photo; returns JPEG bytes, or null if the customer cancelled.
abstract interface class PhotoCropper {
  Future<Uint8List?> crop(BuildContext context, String sourcePath, CropSpec spec);
}

class ImageCropperPhotoCropper implements PhotoCropper {
  const ImageCropperPhotoCropper();

  @override
  Future<Uint8List?> crop(BuildContext context, String sourcePath, CropSpec spec) async {
    final cropped = await ImageCropper().cropImage(
      sourcePath: sourcePath,
      compressFormat: ImageCompressFormat.jpg,
      compressQuality: CropSpec.quality,
      maxWidth: CropSpec.maxSide,
      maxHeight: CropSpec.maxSide,
      aspectRatio: spec.aspectRatio,
      uiSettings: [
        AndroidUiSettings(
          toolbarTitle: spec.title,
          toolbarColor: AppColors.primaryDark,
          toolbarWidgetColor: Colors.white,
          activeControlsWidgetColor: AppColors.primary,
          lockAspectRatio: spec.locked,
          hideBottomControls: spec.locked,
        ),
        IOSUiSettings(
          title: spec.title,
          aspectRatioLockEnabled: spec.locked,
          resetAspectRatioEnabled: !spec.locked,
          aspectRatioPickerButtonHidden: spec.locked,
        ),
        if (context.mounted) WebUiSettings(context: context),
      ],
    );
    return cropped?.readAsBytes();
  }
}

final photoCropperProvider = Provider<PhotoCropper>((_) => const ImageCropperPhotoCropper());
final imagePickerProvider = Provider<ImagePicker>((_) => ImagePicker());

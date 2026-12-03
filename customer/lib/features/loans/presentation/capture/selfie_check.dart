import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:material_ui/material_ui.dart';

import 'selfie_camera_screen.dart';

/// Head turned or tilted further than this (degrees) is not a usable KYC selfie.
const maxHeadAngle = 35.0;

/// What is wrong with a selfie, judged from the faces found in it; null when it shows exactly one face looking at the camera.
String? selfieProblem(List<Face> faces) {
  if (faces.isEmpty) return 'No face found. Center your face in the circle.';
  if (faces.length > 1) return 'More than one face. Only you should be in the photo.';
  final face = faces.single;
  if ((face.headEulerAngleY ?? 0).abs() > maxHeadAngle) return 'Face the camera straight on.';
  if ((face.headEulerAngleZ ?? 0).abs() > maxHeadAngle) return 'Keep your head straight.';
  return null;
}

/// Finds faces in an image file.
abstract interface class FaceScanner {
  Future<List<Face>> scan(String imagePath);
}

class MlKitFaceScanner implements FaceScanner {
  final _detector = FaceDetector(options: FaceDetectorOptions(performanceMode: FaceDetectorMode.fast, minFaceSize: 0.15));

  @override
  Future<List<Face>> scan(String imagePath) => _detector.processImage(InputImage.fromFilePath(imagePath));

  Future<void> close() => _detector.close();
}

/// Takes a live selfie that has passed the face checks; JPEG bytes, or null if the customer backed out.
abstract interface class SelfieCapture {
  Future<Uint8List?> capture(BuildContext context);
}

class CameraSelfieCapture implements SelfieCapture {
  const CameraSelfieCapture();

  @override
  Future<Uint8List?> capture(BuildContext context) => Navigator.of(context, rootNavigator: true)
      .push<Uint8List>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => const SelfieCameraScreen()));
}

final faceScannerProvider = Provider<FaceScanner>((ref) {
  final scanner = MlKitFaceScanner();
  ref.onDispose(scanner.close);
  return scanner;
});

final selfieCaptureProvider = Provider<SelfieCapture>((_) => const CameraSelfieCapture());

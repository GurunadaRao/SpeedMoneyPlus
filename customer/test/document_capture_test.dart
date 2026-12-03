import 'dart:typed_data';

import 'package:customer/features/loans/domain/loan_models.dart';
import 'package:customer/features/loans/domain/loan_repository.dart';
import 'package:customer/features/loans/presentation/capture/photo_cropper.dart';
import 'package:customer/features/loans/presentation/capture/selfie_check.dart';
import 'package:customer/features/loans/presentation/loan_providers.dart';
import 'package:customer/features/loans/presentation/screens/loan_step_screens.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

final _loan = Loan.fromJson({
  'loanId': 'ln_1',
  'status': 'UNDER_REVIEW',
  'version': 1,
  'product': {'title': 'Gold Loan'},
  'terms': {'principalPaise': 5000000, 'tenureMonths': 6, 'flatRateBps': 1200, 'frequency': 'monthly'},
  'quote': {
    'principalPaise': 5000000,
    'interestPaise': 500000,
    'totalPayablePaise': 5500000,
    'instalments': List.filled(6, 916666),
    'charges': [],
    'netDisbursalPaise': 5000000,
    'aprPercent': 20.0,
  },
  'checklist': {},
  'returns': [],
});

class _FakeLoans implements LoanRepository {
  final uploads = <DocKind, PickedDocument>{};

  @override
  Future<Loan> loan(String loanId) async => _loan;
  @override
  Future<String> uploadDocument(String loanId, DocKind kind, PickedDocument file) async {
    uploads[kind] = file;
    return 'ref_${kind.wire}';
  }

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

class _FakeCropper implements PhotoCropper {
  final specs = <CropSpec>[];
  final paths = <String>[];

  @override
  Future<Uint8List?> crop(BuildContext context, String sourcePath, CropSpec spec) async {
    specs.add(spec);
    paths.add(sourcePath);
    return Uint8List.fromList([0xFF, 0xD8, 1, 2, 3]);
  }
}

class _FakePicker implements ImagePicker {
  final sources = <ImageSource>[];

  @override
  dynamic noSuchMethod(Invocation i) {
    if (i.memberName != #pickImage) throw UnimplementedError('${i.memberName}');
    sources.add(i.namedArguments[#source] as ImageSource);
    return Future<XFile?>.value(XFile('/tmp/raw_photo.jpg'));
  }
}

class _FakeSelfie implements SelfieCapture {
  int calls = 0;

  @override
  Future<Uint8List?> capture(BuildContext context) async {
    calls++;
    return Uint8List.fromList([0xFF, 0xD8, 9]);
  }
}

Face _face({double? yaw, double? roll}) =>
    Face(boundingBox: const Rect.fromLTWH(0, 0, 200, 200), landmarks: const {}, contours: const {}, headEulerAngleY: yaw, headEulerAngleZ: roll);

void main() {
  group('crop spec', () {
    test('signature is locked to 3:1 with no ratio picker', () {
      final s = CropSpec.forKind(DocKind.signature);
      expect(s.locked, isTrue);
      expect(s.aspectRatio!.ratioX / s.aspectRatio!.ratioY, 3);
    });

    test('other documents crop freely', () {
      for (final k in [DocKind.aadhaar, DocKind.pan, DocKind.asset]) {
        final s = CropSpec.forKind(k);
        expect(s.locked, isFalse, reason: k.wire);
        expect(s.aspectRatio, isNull, reason: k.wire);
      }
      expect(CropSpec.maxSide, 1600);
      expect(CropSpec.quality, 85);
    });
  });

  group('selfie face check', () {
    test('rejects no face', () => expect(selfieProblem([]), contains('No face')));
    test('rejects more than one face', () => expect(selfieProblem([_face(), _face()]), contains('More than one face')));
    test('rejects a turned head', () => expect(selfieProblem([_face(yaw: 40)]), contains('straight on')));
    test('rejects a tilted head', () => expect(selfieProblem([_face(roll: -40)]), contains('head straight')));
    test('accepts one frontal face', () => expect(selfieProblem([_face(yaw: 10, roll: -5)]), isNull));
  });

  group('KYC upload flow', () {
    late _FakeLoans repo;
    late _FakeCropper cropper;
    late _FakePicker picker;
    late _FakeSelfie selfie;

    setUp(() {
      repo = _FakeLoans();
      cropper = _FakeCropper();
      picker = _FakePicker();
      selfie = _FakeSelfie();
    });

    Future<void> pumpKyc(WidgetTester tester) async {
      // Tall phone-sized view so every upload tile and the source sheet fit on screen.
      tester.view.physicalSize = const Size(1080, 3200);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          loanRepositoryProvider.overrideWithValue(repo),
          photoCropperProvider.overrideWithValue(cropper),
          imagePickerProvider.overrideWithValue(picker),
          selfieCaptureProvider.overrideWithValue(selfie),
        ],
        child: const MaterialApp(home: KycScreen(loanId: 'ln_1')),
      ));
      await tester.pumpAndSettle();
    }

    Future<void> tapTile(WidgetTester tester, String label) async {
      final tile = find.widgetWithText(DocumentTile, label);
      await tester.ensureVisible(tile);
      await tester.tap(tile);
      await tester.pumpAndSettle();
    }

    testWidgets('signature photo is cropped locked 3:1 and the cropped bytes are uploaded', (tester) async {
      await pumpKyc(tester);
      await tapTile(tester, 'Signature');
      expect(find.text('Choose a PDF'), findsNothing);
      await tester.tap(find.text('Choose from gallery'));
      await tester.pumpAndSettle();

      expect(picker.sources, [ImageSource.gallery]);
      expect(cropper.paths, ['/tmp/raw_photo.jpg']);
      expect(cropper.specs.single.locked, isTrue);
      final up = repo.uploads[DocKind.signature]!;
      expect(up.bytes, [0xFF, 0xD8, 1, 2, 3]);
      expect(up.mime, 'image/jpeg');
    });

    testWidgets('PAN photo is cropped freely', (tester) async {
      await pumpKyc(tester);
      await tapTile(tester, 'PAN card');
      await tester.tap(find.text('Choose from gallery'));
      await tester.pumpAndSettle();

      expect(cropper.specs.single.locked, isFalse);
      expect(repo.uploads[DocKind.pan]!.bytes, [0xFF, 0xD8, 1, 2, 3]);
    });

    testWidgets('selfie goes straight to the face-checked camera, no gallery or cropper', (tester) async {
      await pumpKyc(tester);
      await tapTile(tester, 'Selfie');

      expect(find.text('Choose from gallery'), findsNothing);
      expect(selfie.calls, 1);
      expect(cropper.specs, isEmpty);
      expect(repo.uploads[DocKind.selfie]!.bytes, [0xFF, 0xD8, 9]);
      expect(repo.uploads[DocKind.selfie]!.mime, 'image/jpeg');
    });
  });
}

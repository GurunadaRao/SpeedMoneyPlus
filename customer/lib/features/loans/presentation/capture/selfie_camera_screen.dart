import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text_theme.dart';
import 'selfie_check.dart';

const _ok = Color(0xFF10B981);
const _bad = Color(0xFFEF4444);
const _startHint = 'Position your face inside the circle';

/// Front camera only, no gallery. Each shot is checked with ML Kit face detection (exactly one face, looking at the
/// camera) and is only handed back once it passes; otherwise the customer is told what to fix and shoots again.
class SelfieCameraScreen extends ConsumerStatefulWidget {
  const SelfieCameraScreen({super.key});

  @override
  ConsumerState<SelfieCameraScreen> createState() => _SelfieCameraScreenState();
}

class _SelfieCameraScreenState extends ConsumerState<SelfieCameraScreen> with WidgetsBindingObserver {
  CameraController? _controller;
  String? _error;
  bool _busy = false;
  bool? _faceOk; // null until the first shot is checked
  String _hint = _startHint;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    if (state == AppLifecycleState.inactive) {
      _controller = null;
      c.dispose();
      setState(() {});
    } else if (state == AppLifecycleState.resumed) {
      _start();
    }
  }

  Future<void> _start() async {
    setState(() => _error = null);
    try {
      final front = (await availableCameras()).where((c) => c.lensDirection == CameraLensDirection.front).firstOrNull;
      if (front == null) return _fail('This phone has no front camera. A live selfie needs one.');
      final c = CameraController(front, ResolutionPreset.high, enableAudio: false);
      await c.initialize();
      if (!mounted) return await c.dispose();
      setState(() => _controller = c);
    } on CameraException catch (e) {
      _fail(e.code.startsWith('CameraAccessDenied')
          ? 'Allow camera access in your phone settings to take your selfie.'
          : 'We couldn’t start the front camera. Please try again.');
    }
  }

  void _fail(String message) {
    if (mounted) setState(() => _error = message);
  }

  Future<void> _shoot() async {
    final c = _controller;
    if (c == null || _busy) return;
    setState(() {
      _busy = true;
      _hint = 'Checking your photo…';
    });
    String? problem;
    try {
      final shot = await c.takePicture();
      problem = selfieProblem(await ref.read(faceScannerProvider).scan(shot.path));
      if (problem == null) {
        final bytes = await shot.readAsBytes();
        if (mounted) Navigator.of(context).pop(bytes);
        return;
      }
    } catch (_) {
      problem = 'We couldn’t check that photo. Please try again.';
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _faceOk = false;
        _hint = problem!;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(fit: StackFit.expand, children: [
          if (_error != null)
            _CameraError(message: _error!, onRetry: _start)
          else if (c == null || !c.value.isInitialized)
            const Center(child: CircularProgressIndicator(color: AppColors.primary))
          else ...[
            Center(child: CameraPreview(c)),
            CustomPaint(painter: FaceGuidePainter(color: _faceOk == false ? _bad : (_faceOk == true ? _ok : Colors.white))),
            Positioned(left: 20, right: 20, top: 72, child: _HintBadge(text: _hint, color: _faceOk == false ? _bad : Colors.white70)),
            Positioned(left: 0, right: 0, bottom: 28, child: Center(child: _Shutter(busy: _busy, onTap: _shoot))),
          ],
          Positioned(top: 12, left: 16, child: _RoundButton(icon: LucideIcons.x, onTap: () => Navigator.of(context).pop())),
          const Positioned(top: 16, left: 0, right: 0, child: Center(child: _FrontOnlyBadge())),
        ]),
      ),
    );
  }
}

/// Dims everything outside a circular face guide; the ring turns red when the last shot failed the check.
class FaceGuidePainter extends CustomPainter {
  const FaceGuidePainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * 0.42);
    final radius = math.min(size.width, size.height) * 0.38;
    final hole = Path()..addOval(Rect.fromCircle(center: center, radius: radius));
    final dim = Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & size), hole);
    canvas.drawPath(dim, Paint()..color = Colors.black.withValues(alpha: 0.55));
    canvas.drawCircle(center, radius, Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5);
  }

  @override
  bool shouldRepaint(FaceGuidePainter old) => old.color != color;
}

class _HintBadge extends StatelessWidget {
  const _HintBadge({required this.text, required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.75),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: color, width: 1.5),
          ),
          child: Text(text, textAlign: TextAlign.center, style: AppFont.style(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
        ),
      );
}

class _Shutter extends StatelessWidget {
  const _Shutter({required this.busy, required this.onTap});
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'Take selfie',
        child: GestureDetector(
          onTap: busy ? null : onTap,
          child: Container(
            width: 78,
            height: 78,
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 4)),
            child: DecoratedBox(
              decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
              child: Center(
                child: busy
                    ? const SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 3, color: AppColors.primary))
                    : const Icon(LucideIcons.camera, color: AppColors.primary, size: 28),
              ),
            ),
          ),
        ),
      );
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => IconButton(
        onPressed: onTap,
        style: IconButton.styleFrom(backgroundColor: Colors.black.withValues(alpha: 0.5)),
        icon: Icon(icon, color: Colors.white, size: 20),
        tooltip: 'Close',
      );
}

class _FrontOnlyBadge extends StatelessWidget {
  const _FrontOnlyBadge();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(color: AppColors.primary, borderRadius: BorderRadius.circular(20)),
        child: Text('FRONT CAMERA ONLY', style: AppFont.style(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.5)),
      );
}

class _CameraError extends StatelessWidget {
  const _CameraError({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(LucideIcons.cameraOff, color: _bad, size: 42),
            const SizedBox(height: 16),
            Text('Front camera required', style: AppFont.style(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(message, textAlign: TextAlign.center, style: AppFont.style(color: Colors.white70, fontSize: 13, height: 1.5)),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: onRetry,
              style: FilledButton.styleFrom(backgroundColor: AppColors.primary),
              icon: const Icon(LucideIcons.refreshCw, size: 16),
              label: const Text('Try again'),
            ),
          ]),
        ),
      );
}

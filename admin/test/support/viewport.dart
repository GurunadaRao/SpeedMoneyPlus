import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Size;

/// Set by overflow sweeps; when non-null every `applyViewport` uses it (and a 1.3 text scale).
Size? sweepSize;

const sweepSizes = <Size>[Size(360, 740), Size(400, 800), Size(800, 1200)];

/// Sizes the test view; honours an active overflow sweep.
void applyViewport(WidgetTester t, Size fallback) {
  final sweep = sweepSize;
  t.view.physicalSize = sweep ?? fallback;
  t.view.devicePixelRatio = 1;
  if (sweep != null) t.platformDispatcher.textScaleFactorTestValue = 1.3;
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
}

/// Registers one test per viewport; [body] pumps screens (via the file's own `_pump`) and the test fails on any
/// framework exception such as a RenderFlex overflow.
void overflowSweep(String name, Future<void> Function(WidgetTester t) body) {
  for (final s in sweepSizes) {
    testWidgets('overflow: $name @${s.width.toInt()}x${s.height.toInt()} x1.3', (t) async {
      sweepSize = s;
      final original = FlutterError.onError;
      FlutterError.onError = (d) {
        FlutterError.dumpErrorToConsole(d);
        original?.call(d);
      };
      addTearDown(() => FlutterError.onError = original);
      addTearDown(() => sweepSize = null);
      await body(t);
      expect(t.takeException(), isNull);
    });
  }
}

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../data/models/inknote_model.dart' as model;
import '../widgets/latex_widget.dart';

/// Rasterizes a canvas LaTeX block to PNG bytes, for embedding in the
/// PDF/PNG note exporters (`pdf_exporter.dart`), which build a
/// `pw.Document`/raster pipeline rather than a Flutter widget tree and so
/// cannot host a live [LatexWidget] directly.
///
/// This mounts the equation into the app's own [Overlay] (off-screen) and
/// captures it with a real, frame-scheduled [RenderRepaintBoundary] — a
/// manually-built, detached `RenderView`/`PipelineOwner` pair was tried first
/// but `Image.toByteData` hangs indefinitely on an image produced that way
/// (reproduced under `flutter_tester`; the image the engine hands back from
/// an orphan render tree never finishes encoding). Rendering inside the real,
/// already-running tree avoids that: it is the same mechanism golden-file
/// tests and widget-to-image packages rely on.
Future<Uint8List?> renderLatexToPngBytes(
  BuildContext context,
  model.LatexData eq, {
  double pixelRatio = 3.0,
}) async {
  final size = Size(eq.width, eq.height);
  if (size.width <= 0 || size.height <= 0) return null;

  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return null;

  final boundaryKey = GlobalKey();
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (context) => Positioned(
      left: -size.width - 200,
      top: -size.height - 200,
      child: IgnorePointer(
        child: RepaintBoundary(
          key: boundaryKey,
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: Material(
              color: Colors.transparent,
              child: FittedBox(
                fit: BoxFit.contain,
                child: LatexWidget(
                  tex: eq.tex,
                  fontSize: eq.fontSize,
                  color: Color(eq.colorValue),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  overlay.insert(entry);
  try {
    // One frame lays it out with fallback metrics if the KaTeX fonts
    // haven't loaded yet; a second one picks up the relayout once they have.
    await WidgetsBinding.instance.endOfFrame;
    await WidgetsBinding.instance.endOfFrame;

    final renderObject = boundaryKey.currentContext?.findRenderObject();
    if (renderObject is! RenderRepaintBoundary) return null;

    final image = await renderObject.toImage(pixelRatio: pixelRatio);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return byteData?.buffer.asUint8List();
  } finally {
    entry.remove();
  }
}

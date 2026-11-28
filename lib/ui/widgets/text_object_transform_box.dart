import 'package:material_ui/material_ui.dart';

/// Hit-test for canvas text blocks.
///
/// Text blocks are fixed-position, fixed-width inline blocks (same model as
/// checklist rows): no drag, no resize, no visible selection border or
/// handles. The only interaction left is "did this tap land inside the
/// block's rendered bounds" — used by CanvasWidget's shared raw Listener
/// (`_handleTextObjectPointerDown/Move/Up`) to select/enter-edit a block.
class TextObjectHit {
  static bool hitTest(Rect bounds, Offset canvasPoint) {
    const pad = 8.0;
    return bounds.inflate(pad).contains(canvasPoint);
  }
}

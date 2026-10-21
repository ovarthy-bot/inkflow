import 'dart:math';
import 'package:flutter/material.dart';
import '../../data/models/inknote_model.dart';
import '../../widgets/latex_widget.dart';

enum LatexHitTarget {
  none,
  body,
  rotate,
  handleTL,
  handleTC,
  handleTR,
  handleCL,
  handleCR,
  handleBL,
  handleBC,
  handleBR,
  delete,
}

/// Hit-test and transform math for canvas LaTeX blocks — mirrors
/// [ImageTransformHit] (see image_transform_box.dart) so equations move,
/// resize and rotate exactly like images. The drawing [Listener] sits above
/// the rendered box, so gestures are applied from [CanvasWidget] using these
/// static helpers instead of GestureDetectors on the box itself.
class LatexTransformHit {
  static const double handleSize = 16.0;
  static const double rotationLineLength = 36.0;
  static const double deleteBtnSize = 28.0;

  static Offset toLocal(LatexData eq, Offset canvasPoint) {
    final cx = eq.x + eq.width / 2;
    final cy = eq.y + eq.height / 2;
    final dx = canvasPoint.dx - cx;
    final dy = canvasPoint.dy - cy;
    final c = cos(-eq.rotation);
    final s = sin(-eq.rotation);
    return Offset(
      dx * c - dy * s + eq.width / 2,
      dx * s + dy * c + eq.height / 2,
    );
  }

  static void _nudgeOrigin(LatexData eq, double localDx, double localDy) {
    eq.x += localDx * cos(eq.rotation) - localDy * sin(eq.rotation);
    eq.y += localDx * sin(eq.rotation) + localDy * cos(eq.rotation);
  }

  static bool _near(Offset local, double x, double y, double hit) {
    return (local - Offset(x, y)).distance <= hit / 2;
  }

  static LatexHitTarget hitTest(
    LatexData eq,
    Offset canvasPoint, {
    required bool selected,
  }) {
    final local = toLocal(eq, canvasPoint);
    final w = eq.width;
    final h = eq.height;

    if (selected) {
      if (_near(local, w, 0, deleteBtnSize + 8)) {
        return LatexHitTarget.delete;
      }
      if (_near(local, w / 2, h + rotationLineLength + handleSize * 0.75, 28)) {
        return LatexHitTarget.rotate;
      }
      if (_near(local, 0, 0, 28)) return LatexHitTarget.handleTL;
      if (_near(local, w / 2, 0, 28)) return LatexHitTarget.handleTC;
      if (_near(local, w, 0, 28)) return LatexHitTarget.handleTR;
      if (_near(local, 0, h / 2, 28)) return LatexHitTarget.handleCL;
      if (_near(local, w, h / 2, 28)) return LatexHitTarget.handleCR;
      if (_near(local, 0, h, 28)) return LatexHitTarget.handleBL;
      if (_near(local, w / 2, h, 28)) return LatexHitTarget.handleBC;
      if (_near(local, w, h, 28)) return LatexHitTarget.handleBR;
    }

    const pad = 8.0;
    if (local.dx >= -pad &&
        local.dy >= -pad &&
        local.dx <= w + pad &&
        local.dy <= h + pad) {
      return LatexHitTarget.body;
    }
    return LatexHitTarget.none;
  }

  static void applyDrag(
    LatexData eq,
    LatexHitTarget target,
    Offset fromCanvas,
    Offset toCanvas,
  ) {
    if (target == LatexHitTarget.body) {
      eq.x += toCanvas.dx - fromCanvas.dx;
      eq.y += toCanvas.dy - fromCanvas.dy;
      return;
    }

    if (target == LatexHitTarget.rotate) {
      final c = Offset(eq.x + eq.width / 2, eq.y + eq.height / 2);
      eq.rotation = atan2(toCanvas.dy - c.dy, toCanvas.dx - c.dx) - pi / 2;
      return;
    }

    final fromL = toLocal(eq, fromCanvas);
    final toL = toLocal(eq, toCanvas);
    final d = toL - fromL;
    const minSize = 40.0;
    final aspect = eq.width / eq.height;

    void setSize(double newW, double newH, {double ox = 0, double oy = 0}) {
      if (newW < minSize || newH < minSize) return;
      _nudgeOrigin(eq, ox, oy);
      eq.width = newW;
      eq.height = newH;
    }

    switch (target) {
      case LatexHitTarget.handleBR:
        setSize(eq.width + d.dx, (eq.width + d.dx) / aspect);
        break;
      case LatexHitTarget.handleBL:
        {
          final newW = eq.width - d.dx;
          final newH = newW / aspect;
          setSize(newW, newH, ox: eq.width - newW);
        }
        break;
      case LatexHitTarget.handleTR:
        {
          final newW = eq.width + d.dx;
          final newH = newW / aspect;
          setSize(newW, newH, oy: eq.height - newH);
        }
        break;
      case LatexHitTarget.handleTL:
        {
          final newW = eq.width - d.dx;
          final newH = newW / aspect;
          setSize(newW, newH, ox: eq.width - newW, oy: eq.height - newH);
        }
        break;
      case LatexHitTarget.handleCR:
        setSize(eq.width + d.dx, eq.height);
        break;
      case LatexHitTarget.handleCL:
        {
          final newW = eq.width - d.dx;
          setSize(newW, eq.height, ox: eq.width - newW);
        }
        break;
      case LatexHitTarget.handleBC:
        setSize(eq.width, eq.height + d.dy);
        break;
      case LatexHitTarget.handleTC:
        {
          final newH = eq.height - d.dy;
          setSize(eq.width, newH, oy: eq.height - newH);
        }
        break;
      default:
        break;
    }
  }
}

/// Visual overlay for a canvas LaTeX block. Pure presentation — all gestures
/// are handled upstream by [CanvasWidget] via [LatexTransformHit] (see the
/// doc comment on that class for why).
class LatexTransformBox extends StatelessWidget {
  final LatexData latexData;
  final bool isSelected;
  // Metin kutularıyla aynı kural (bkz. canvas_widget.dart'taki
  // _resolveRenderedTextColor): karanlık (siyah) tuval arka planında, hâlâ
  // varsayılan siyah renkte olan bir denklem görünmez olur — bu durumda
  // beyaza çevrilir. PDF arka planı her zaman PDF sayfası rengi olan arka
  // planı kullandığı için bu yalnızca ekrandaki canlı tuval için geçerlidir.
  final bool invertBlackOnDarkCanvas;

  const LatexTransformBox({
    super.key,
    required this.latexData,
    required this.isSelected,
    this.invertBlackOnDarkCanvas = false,
  });

  Color get _resolvedColor {
    if (invertBlackOnDarkCanvas && latexData.colorValue == 0xFF000000) {
      return Colors.white;
    }
    return Color(latexData.colorValue);
  }

  @override
  Widget build(BuildContext context) {
    const handleSize = LatexTransformHit.handleSize;
    const rotationLineLength = LatexTransformHit.rotationLineLength;

    return Positioned(
      left: latexData.x,
      top: latexData.y,
      child: IgnorePointer(
        child: Transform.rotate(
          angle: latexData.rotation,
          alignment: Alignment.center,
          child: SizedBox(
            width: latexData.width,
            height: latexData.height,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: latexData.width,
                  height: latexData.height,
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    border: isSelected
                        ? Border.all(color: Colors.blueAccent, width: 2)
                        : null,
                  ),
                  child: FittedBox(
                    fit: BoxFit.contain,
                    child: LatexWidget(
                      tex: latexData.tex,
                      fontSize: latexData.fontSize,
                      color: _resolvedColor,
                    ),
                  ),
                ),
                if (isSelected) ...[
                  _handle(Alignment.topLeft, latexData),
                  _handle(Alignment.topCenter, latexData),
                  _handle(Alignment.topRight, latexData),
                  _handle(Alignment.centerLeft, latexData),
                  _handle(Alignment.centerRight, latexData),
                  _handle(Alignment.bottomLeft, latexData),
                  _handle(Alignment.bottomCenter, latexData),
                  _handle(Alignment.bottomRight, latexData),
                  Positioned(
                    bottom: -rotationLineLength - handleSize / 2,
                    left: latexData.width / 2 - handleSize / 2,
                    child: Column(
                      children: [
                        Container(
                          width: 2,
                          height: rotationLineLength,
                          color: Colors.blueAccent,
                        ),
                        Container(
                          width: handleSize * 1.5,
                          height: handleSize * 1.5,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Colors.blueAccent,
                              width: 1.5,
                            ),
                            boxShadow: const [
                              BoxShadow(color: Colors.black26, blurRadius: 4),
                            ],
                          ),
                          child: const Icon(
                            Icons.refresh,
                            size: 14,
                            color: Colors.blueAccent,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    top: -LatexTransformHit.deleteBtnSize / 2,
                    right: -LatexTransformHit.deleteBtnSize / 2,
                    child: Container(
                      width: LatexTransformHit.deleteBtnSize,
                      height: LatexTransformHit.deleteBtnSize,
                      decoration: BoxDecoration(
                        color: Colors.redAccent,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 1.5),
                        boxShadow: const [
                          BoxShadow(color: Colors.black26, blurRadius: 3),
                        ],
                      ),
                      child: const Icon(
                        Icons.close,
                        size: 16,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  static Widget _handle(Alignment alignment, LatexData eq) {
    const handleSize = LatexTransformHit.handleSize;
    double? left, top, right, bottom;

    if (alignment == Alignment.topLeft) {
      left = -handleSize / 2;
      top = -handleSize / 2;
    } else if (alignment == Alignment.topCenter) {
      left = eq.width / 2 - handleSize / 2;
      top = -handleSize / 2;
    } else if (alignment == Alignment.topRight) {
      right = -handleSize / 2;
      top = -handleSize / 2;
    } else if (alignment == Alignment.centerLeft) {
      left = -handleSize / 2;
      top = eq.height / 2 - handleSize / 2;
    } else if (alignment == Alignment.centerRight) {
      right = -handleSize / 2;
      top = eq.height / 2 - handleSize / 2;
    } else if (alignment == Alignment.bottomLeft) {
      left = -handleSize / 2;
      bottom = -handleSize / 2;
    } else if (alignment == Alignment.bottomCenter) {
      left = eq.width / 2 - handleSize / 2;
      bottom = -handleSize / 2;
    } else if (alignment == Alignment.bottomRight) {
      right = -handleSize / 2;
      bottom = -handleSize / 2;
    }

    return Positioned(
      left: left,
      top: top,
      right: right,
      bottom: bottom,
      child: Container(
        width: handleSize,
        height: handleSize,
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: Colors.blueAccent, width: 2),
          shape: BoxShape.circle,
          boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 2)],
        ),
      ),
    );
  }
}

import 'dart:io';
import 'dart:math';
import 'package:material_ui/material_ui.dart';
import '../../data/models/inknote_model.dart';
import '../../utils/image_manipulation_helper.dart';

enum ImageHitTarget {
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
  menuCrop,
  menuCut,
  menuPaste,
  menuCopy,
  menuDelete,
}

/// Hit-test and transform math for canvas images.
///
/// The drawing [Listener] sits above this widget, so gestures are applied
/// from [CanvasWidget] using these helpers — otherwise InteractiveViewer
/// and S-Pen drawing steal the pointer.
class ImageTransformHit {
  static const double handleSize = 16.0;
  static const double handleHit = 28.0;
  static const double rotationLineLength = 36.0;
  // Araç çubuğu (Kırp / Kes / Yapıştır / Kopyala / Sil): orijinalin 2x büyüklüğü.
  // (Orijinal değerler: yükseklik 48, düğme 40, ikon 20, yatay boşluk 8.)
  static const double menuHeight = 96.0;
  static const double menuBtn = 80.0;
  static const double menuPadding = 16.0;
  static const double menuGap = 24.0;
  static const double menuIconSize = 40.0;

  /// Menünün, resmin (döndürülmemiş) sol-üst köşesine göre varsayılan konumu:
  /// resmin üstünde, [menuGap] boşlukla.
  static const double menuTop = -(menuHeight + menuGap);

  static double menuWidth({required bool showPaste}) {
    final buttons = showPaste ? 5 : 4;
    return menuPadding * 2 + buttons * menuBtn;
  }

  /// Menünün dikey konumu. Resim tuvalin üst kenarına yakınsa menü üstte
  /// sığmaz (tuval dışında kalır, dokunulamaz); bu durumda resmin içine,
  /// üst kenara yakın yerleştirilir. Çizim ve dokunma testi aynı değeri kullanır.
  static double menuTopFor(ImageData img) {
    final centerY = img.y + img.height / 2;
    // Menü merkezinin resim merkezine göre dikey yerel konumu (yatay kayma yok).
    final relY = menuTop + menuHeight / 2 - img.height / 2;
    final canvasY = centerY + relY * cos(img.rotation);
    final canvasTop = canvasY - menuHeight / 2;
    return canvasTop < 4 ? 12.0 : menuTop;
  }

  static Offset toLocal(ImageData img, Offset canvasPoint) {
    final cx = img.x + img.width / 2;
    final cy = img.y + img.height / 2;
    final dx = canvasPoint.dx - cx;
    final dy = canvasPoint.dy - cy;
    final c = cos(-img.rotation);
    final s = sin(-img.rotation);
    return Offset(
      dx * c - dy * s + img.width / 2,
      dx * s + dy * c + img.height / 2,
    );
  }

  static void _nudgeOrigin(ImageData img, double localDx, double localDy) {
    img.x += localDx * cos(img.rotation) - localDy * sin(img.rotation);
    img.y += localDx * sin(img.rotation) + localDy * cos(img.rotation);
  }

  static bool _near(Offset local, double x, double y) {
    return (local - Offset(x, y)).distance <= handleHit / 2;
  }

  static ImageHitTarget hitTest(
    ImageData img,
    Offset canvasPoint, {
    required bool selected,
    required bool showPaste,
  }) {
    final local = toLocal(img, canvasPoint);
    final w = img.width;
    final h = img.height;

    if (selected) {
      final mw = menuWidth(showPaste: showPaste);
      final menuRect = Rect.fromLTWH(
        (w - mw) / 2,
        menuTopFor(img),
        mw,
        menuHeight,
      );
      if (menuRect.contains(local)) {
        final relX = local.dx - menuRect.left - menuPadding;
        final index = (relX / menuBtn).floor().clamp(0, showPaste ? 4 : 3);
        const withPaste = [
          ImageHitTarget.menuCrop,
          ImageHitTarget.menuCut,
          ImageHitTarget.menuPaste,
          ImageHitTarget.menuCopy,
          ImageHitTarget.menuDelete,
        ];
        const withoutPaste = [
          ImageHitTarget.menuCrop,
          ImageHitTarget.menuCut,
          ImageHitTarget.menuCopy,
          ImageHitTarget.menuDelete,
        ];
        return showPaste ? withPaste[index] : withoutPaste[index];
      }

      if (_near(local, w / 2, h + rotationLineLength + handleSize * 0.75)) {
        return ImageHitTarget.rotate;
      }
      if (_near(local, 0, 0)) return ImageHitTarget.handleTL;
      if (_near(local, w / 2, 0)) return ImageHitTarget.handleTC;
      if (_near(local, w, 0)) return ImageHitTarget.handleTR;
      if (_near(local, 0, h / 2)) return ImageHitTarget.handleCL;
      if (_near(local, w, h / 2)) return ImageHitTarget.handleCR;
      if (_near(local, 0, h)) return ImageHitTarget.handleBL;
      if (_near(local, w / 2, h)) return ImageHitTarget.handleBC;
      if (_near(local, w, h)) return ImageHitTarget.handleBR;
    }

    const pad = 8.0;
    if (local.dx >= -pad &&
        local.dy >= -pad &&
        local.dx <= w + pad &&
        local.dy <= h + pad) {
      return ImageHitTarget.body;
    }
    return ImageHitTarget.none;
  }

  static bool isMenu(ImageHitTarget t) =>
      t == ImageHitTarget.menuCrop ||
      t == ImageHitTarget.menuCut ||
      t == ImageHitTarget.menuPaste ||
      t == ImageHitTarget.menuCopy ||
      t == ImageHitTarget.menuDelete;

  static String? menuAction(ImageHitTarget t) {
    switch (t) {
      case ImageHitTarget.menuCrop:
        return 'crop';
      case ImageHitTarget.menuCut:
        return 'cut';
      case ImageHitTarget.menuPaste:
        return 'paste';
      case ImageHitTarget.menuCopy:
        return 'copy';
      case ImageHitTarget.menuDelete:
        return 'delete';
      default:
        return null;
    }
  }

  static void applyDrag(
    ImageData img,
    ImageHitTarget target,
    Offset fromCanvas,
    Offset toCanvas,
  ) {
    if (target == ImageHitTarget.body) {
      img.x += toCanvas.dx - fromCanvas.dx;
      img.y += toCanvas.dy - fromCanvas.dy;
      return;
    }

    if (target == ImageHitTarget.rotate) {
      final c = Offset(img.x + img.width / 2, img.y + img.height / 2);
      img.rotation = atan2(toCanvas.dy - c.dy, toCanvas.dx - c.dx) - pi / 2;
      return;
    }

    final fromL = toLocal(img, fromCanvas);
    final toL = toLocal(img, toCanvas);
    final d = toL - fromL;
    const minSize = 48.0;
    final aspect = img.width / img.height;

    void setSize(double newW, double newH, {double ox = 0, double oy = 0}) {
      if (newW < minSize || newH < minSize) return;
      _nudgeOrigin(img, ox, oy);
      img.width = newW;
      img.height = newH;
    }

    switch (target) {
      case ImageHitTarget.handleBR:
        setSize(img.width + d.dx, (img.width + d.dx) / aspect);
        break;
      case ImageHitTarget.handleBL:
        {
          final newW = img.width - d.dx;
          final newH = newW / aspect;
          setSize(newW, newH, ox: img.width - newW);
        }
        break;
      case ImageHitTarget.handleTR:
        {
          final newW = img.width + d.dx;
          final newH = newW / aspect;
          setSize(newW, newH, oy: img.height - newH);
        }
        break;
      case ImageHitTarget.handleTL:
        {
          final newW = img.width - d.dx;
          final newH = newW / aspect;
          setSize(newW, newH, ox: img.width - newW, oy: img.height - newH);
        }
        break;
      case ImageHitTarget.handleCR:
        setSize(img.width + d.dx, img.height);
        break;
      case ImageHitTarget.handleCL:
        {
          final newW = img.width - d.dx;
          setSize(newW, img.height, ox: img.width - newW);
        }
        break;
      case ImageHitTarget.handleBC:
        setSize(img.width, img.height + d.dy);
        break;
      case ImageHitTarget.handleTC:
        {
          final newH = img.height - d.dy;
          setSize(img.width, newH, oy: img.height - newH);
        }
        break;
      default:
        break;
    }
  }
}

class ImageTransformBox extends StatelessWidget {
  final ImageData imageData;
  final bool isSelected;

  const ImageTransformBox({
    super.key,
    required this.imageData,
    required this.isSelected,
  });

  @override
  Widget build(BuildContext context) {
    const handleSize = ImageTransformHit.handleSize;
    const rotationLineLength = ImageTransformHit.rotationLineLength;
    final showPaste = ImageManipulationHelper.hasClipboardImage;
    final mw = ImageTransformHit.menuWidth(showPaste: showPaste);

    return Positioned(
      left: imageData.x,
      top: imageData.y,
      child: IgnorePointer(
        child: Transform.rotate(
          angle: imageData.rotation,
          alignment: Alignment.center,
          child: SizedBox(
            width: imageData.width,
            height: imageData.height,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: imageData.width,
                  height: imageData.height,
                  decoration: BoxDecoration(
                    border: isSelected
                        ? Border.all(color: Colors.blueAccent, width: 2)
                        : null,
                  ),
                  child: Image.file(File(imageData.path), fit: BoxFit.fill),
                ),
                if (isSelected) ...[
                  Positioned(
                    top: ImageTransformHit.menuTopFor(imageData),
                    left: (imageData.width - mw) / 2,
                    child: _FloatingImageMenu(showPaste: showPaste),
                  ),
                  _handle(Alignment.topLeft, imageData),
                  _handle(Alignment.topCenter, imageData),
                  _handle(Alignment.topRight, imageData),
                  _handle(Alignment.centerLeft, imageData),
                  _handle(Alignment.centerRight, imageData),
                  _handle(Alignment.bottomLeft, imageData),
                  _handle(Alignment.bottomCenter, imageData),
                  _handle(Alignment.bottomRight, imageData),
                  Positioned(
                    bottom: -rotationLineLength - handleSize / 2,
                    left: imageData.width / 2 - handleSize / 2,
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
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  static Widget _handle(Alignment alignment, ImageData img) {
    const handleSize = ImageTransformHit.handleSize;
    double? left, top, right, bottom;

    if (alignment == Alignment.topLeft) {
      left = -handleSize / 2;
      top = -handleSize / 2;
    } else if (alignment == Alignment.topCenter) {
      left = img.width / 2 - handleSize / 2;
      top = -handleSize / 2;
    } else if (alignment == Alignment.topRight) {
      right = -handleSize / 2;
      top = -handleSize / 2;
    } else if (alignment == Alignment.centerLeft) {
      left = -handleSize / 2;
      top = img.height / 2 - handleSize / 2;
    } else if (alignment == Alignment.centerRight) {
      right = -handleSize / 2;
      top = img.height / 2 - handleSize / 2;
    } else if (alignment == Alignment.bottomLeft) {
      left = -handleSize / 2;
      bottom = -handleSize / 2;
    } else if (alignment == Alignment.bottomCenter) {
      left = img.width / 2 - handleSize / 2;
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

class _FloatingImageMenu extends StatelessWidget {
  final bool showPaste;

  const _FloatingImageMenu({required this.showPaste});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: ImageTransformHit.menuHeight,
      padding: const EdgeInsets.symmetric(
        horizontal: ImageTransformHit.menuPadding,
      ),
      decoration: BoxDecoration(
        color: const Color(0xEE1E1E1E),
        borderRadius: BorderRadius.circular(ImageTransformHit.menuHeight / 2),
        boxShadow: const [
          BoxShadow(color: Colors.black45, blurRadius: 6, offset: Offset(0, 3)),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _icon(Icons.crop, 'Kırp'),
          _icon(Icons.content_cut, 'Kes'),
          if (showPaste) _icon(Icons.content_paste, 'Yapıştır'),
          _icon(Icons.content_copy, 'Kopyala'),
          _icon(Icons.delete_outline, 'Sil'),
        ],
      ),
    );
  }

  Widget _icon(IconData icon, String tooltip) {
    return SizedBox(
      width: ImageTransformHit.menuBtn,
      height: ImageTransformHit.menuBtn,
      child: Tooltip(
        message: tooltip,
        child: Icon(
          icon,
          color: Colors.white,
          size: ImageTransformHit.menuIconSize,
        ),
      ),
    );
  }
}

Future<void> showImageCropDialog(
  BuildContext context,
  ImageData imageData,
  void Function(ImageData updated) onUpdate,
) async {
  Rect cropRect = Rect.fromLTWH(0, 0, imageData.width, imageData.height);

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      return AlertDialog(
        contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        title: const Text('Görseli Kırp'),
        content: SizedBox(
          width: 320,
          height: 360,
          child: _ImageCropEditor(
            imageFile: File(imageData.path),
            imageSize: Size(imageData.width, imageData.height),
            initialCrop: cropRect,
            onChanged: (rect) => cropRect = rect,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Vazgeç'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Kırp'),
          ),
        ],
      );
    },
  );

  if (confirmed != true) return;

  final newPath = await ImageManipulationHelper.cropImageFile(
    imageData.path,
    cropRect,
    Size(imageData.width, imageData.height),
  );
  // Sol/üstten kırpınca kalan parça tuvalde aynı yerde kalsın.
  imageData.x +=
      cropRect.left * cos(imageData.rotation) -
      cropRect.top * sin(imageData.rotation);
  imageData.y +=
      cropRect.left * sin(imageData.rotation) +
      cropRect.top * cos(imageData.rotation);
  imageData.path = newPath;
  imageData.width = cropRect.width;
  imageData.height = cropRect.height;
  onUpdate(imageData);
}

class _ImageCropEditor extends StatefulWidget {
  final File imageFile;
  final Size imageSize;
  final Rect initialCrop;
  final ValueChanged<Rect> onChanged;

  const _ImageCropEditor({
    required this.imageFile,
    required this.imageSize,
    required this.initialCrop,
    required this.onChanged,
  });

  @override
  State<_ImageCropEditor> createState() => _ImageCropEditorState();
}

class _ImageCropEditorState extends State<_ImageCropEditor> {
  static const double _minCrop = 48;
  static const double _handle = 22;

  late Rect _crop;
  Size _preview = Size.zero;

  @override
  void initState() {
    super.initState();
    _crop = widget.initialCrop;
  }

  Offset _toImage(Offset preview) {
    if (_preview.width == 0 || _preview.height == 0) return Offset.zero;
    return Offset(
      preview.dx / _preview.width * widget.imageSize.width,
      preview.dy / _preview.height * widget.imageSize.height,
    );
  }

  Rect _toPreview(Rect imageRect) {
    return Rect.fromLTWH(
      imageRect.left / widget.imageSize.width * _preview.width,
      imageRect.top / widget.imageSize.height * _preview.height,
      imageRect.width / widget.imageSize.width * _preview.width,
      imageRect.height / widget.imageSize.height * _preview.height,
    );
  }

  void _apply(Rect next) {
    final max = widget.imageSize;
    final left = next.left.clamp(0.0, max.width - _minCrop);
    final top = next.top.clamp(0.0, max.height - _minCrop);
    final right = next.right.clamp(left + _minCrop, max.width);
    final bottom = next.bottom.clamp(top + _minCrop, max.height);
    _crop = Rect.fromLTRB(
      left.toDouble(),
      top.toDouble(),
      right.toDouble(),
      bottom.toDouble(),
    );
    widget.onChanged(_crop);
    setState(() {});
  }

  void _onHandleDrag(Alignment handle, Offset previewDelta) {
    final d = _toImage(previewDelta);
    var left = _crop.left;
    var top = _crop.top;
    var right = _crop.right;
    var bottom = _crop.bottom;

    if (handle.x < 0) left += d.dx;
    if (handle.x > 0) right += d.dx;
    if (handle.y < 0) top += d.dy;
    if (handle.y > 0) bottom += d.dy;

    _apply(Rect.fromLTRB(left, top, right, bottom));
  }

  void _onMove(Offset previewDelta) {
    final d = _toImage(previewDelta);
    var next = _crop.shift(d);
    if (next.left < 0) next = next.shift(Offset(-next.left, 0));
    if (next.top < 0) next = next.shift(Offset(0, -next.top));
    if (next.right > widget.imageSize.width) {
      next = next.shift(Offset(widget.imageSize.width - next.right, 0));
    }
    if (next.bottom > widget.imageSize.height) {
      next = next.shift(Offset(0, widget.imageSize.height - next.bottom));
    }
    _apply(next);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth;
        final maxH = constraints.maxHeight;
        final aspect = widget.imageSize.width / widget.imageSize.height;
        var w = maxW;
        var h = w / aspect;
        if (h > maxH) {
          h = maxH;
          w = h * aspect;
        }
        _preview = Size(w, h);
        final previewCrop = _toPreview(_crop);

        return Center(
          child: SizedBox(
            width: w,
            height: h,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: Image.file(widget.imageFile, fit: BoxFit.fill),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(painter: _CropDimPainter(previewCrop)),
                  ),
                ),
                Positioned.fromRect(
                  rect: previewCrop,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanUpdate: (details) => _onMove(details.delta),
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.white, width: 2),
                      ),
                    ),
                  ),
                ),
                ..._handles(previewCrop),
              ],
            ),
          ),
        );
      },
    );
  }

  List<Widget> _handles(Rect previewCrop) {
    const handles = <Alignment>[
      Alignment.topLeft,
      Alignment.topCenter,
      Alignment.topRight,
      Alignment.centerLeft,
      Alignment.centerRight,
      Alignment.bottomLeft,
      Alignment.bottomCenter,
      Alignment.bottomRight,
    ];

    return handles.map((align) {
      final cx = previewCrop.left + (align.x + 1) / 2 * previewCrop.width;
      final cy = previewCrop.top + (align.y + 1) / 2 * previewCrop.height;
      final isCorner = align.x != 0 && align.y != 0;
      return Positioned(
        left: cx - _handle / 2,
        top: cy - _handle / 2,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanUpdate: (details) => _onHandleDrag(align, details.delta),
          child: Container(
            width: _handle,
            height: _handle,
            decoration: BoxDecoration(
              color: Colors.white,
              shape: isCorner ? BoxShape.circle : BoxShape.rectangle,
              borderRadius: isCorner ? null : BorderRadius.circular(3),
              border: Border.all(color: Colors.blueAccent, width: 2),
              boxShadow: const [
                BoxShadow(color: Colors.black38, blurRadius: 3),
              ],
            ),
          ),
        ),
      );
    }).toList();
  }
}

/// Tuval üzerinde doğrudan (dialog açmadan) kırpma yapan overlay widget.
/// Resmin üzerine, aynı boyut ve rotasyonda Positioned.
/// [onCropChanged] her handle harekette tetiklenir.
class InPlaceCropOverlay extends StatefulWidget {
  final Size imageSize;
  final Rect cropRect;
  final ValueChanged<Rect> onCropChanged;

  const InPlaceCropOverlay({
    super.key,
    required this.imageSize,
    required this.cropRect,
    required this.onCropChanged,
  });

  @override
  State<InPlaceCropOverlay> createState() => _InPlaceCropOverlayState();
}

class _InPlaceCropOverlayState extends State<InPlaceCropOverlay> {
  static const double _minCrop = 40.0;
  static const double _handleSize = 32.0; // Büyük dokunma hedefi
  static const double _lineWeight = 3.0;

  late Rect _crop;

  @override
  void initState() {
    super.initState();
    _crop = widget.cropRect;
  }

  @override
  void didUpdateWidget(InPlaceCropOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cropRect != widget.cropRect) {
      _crop = widget.cropRect;
    }
  }

  void _apply(Rect next) {
    final w = widget.imageSize.width;
    final h = widget.imageSize.height;
    final left = next.left.clamp(0.0, w - _minCrop);
    final top = next.top.clamp(0.0, h - _minCrop);
    final right = next.right.clamp(left + _minCrop, w);
    final bottom = next.bottom.clamp(top + _minCrop, h);
    setState(() {
      _crop = Rect.fromLTRB(left, top, right, bottom);
    });
    widget.onCropChanged(_crop);
  }

  void _handleMove(Offset delta) {
    var next = _crop.shift(delta);
    final w = widget.imageSize.width;
    final h = widget.imageSize.height;
    if (next.left < 0) next = next.shift(Offset(-next.left, 0));
    if (next.top < 0) next = next.shift(Offset(0, -next.top));
    if (next.right > w) next = next.shift(Offset(w - next.right, 0));
    if (next.bottom > h) next = next.shift(Offset(0, h - next.bottom));
    _apply(next);
  }

  void _handleDrag(Alignment align, Offset delta) {
    var l = _crop.left;
    var t = _crop.top;
    var r = _crop.right;
    var b = _crop.bottom;
    if (align.x < 0) l += delta.dx;
    if (align.x > 0) r += delta.dx;
    if (align.y < 0) t += delta.dy;
    if (align.y > 0) b += delta.dy;
    _apply(Rect.fromLTRB(l, t, r, b));
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.imageSize.width;
    final h = widget.imageSize.height;

    return SizedBox(
      width: w,
      height: h,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // Karartma overlay
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(painter: _CropDimPainter(_crop)),
            ),
          ),

          // Kırpma çerçevesi (sürüklenebilir)
          Positioned.fromRect(
            rect: _crop,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanUpdate: (d) => _handleMove(d.delta),
              child: Container(
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.white, width: _lineWeight),
                ),
              ),
            ),
          ),

          // Köşe ve kenar handle'ları
          ..._buildHandles(w, h),
        ],
      ),
    );
  }

  List<Widget> _buildHandles(double imgW, double imgH) {
    const corners = [
      Alignment.topLeft,
      Alignment.topCenter,
      Alignment.topRight,
      Alignment.centerLeft,
      Alignment.centerRight,
      Alignment.bottomLeft,
      Alignment.bottomCenter,
      Alignment.bottomRight,
    ];
    return corners.map((align) {
      final cx = _crop.left + (align.x + 1) / 2 * _crop.width;
      final cy = _crop.top + (align.y + 1) / 2 * _crop.height;
      final isCorner = align.x.abs() > 0.5 && align.y.abs() > 0.5;
      return Positioned(
        left: cx - _handleSize / 2,
        top: cy - _handleSize / 2,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanUpdate: (d) => _handleDrag(align, d.delta),
          child: Container(
            width: _handleSize,
            height: _handleSize,
            decoration: BoxDecoration(
              color: Colors.white,
              shape: isCorner ? BoxShape.circle : BoxShape.rectangle,
              borderRadius: isCorner ? null : BorderRadius.circular(4),
              border: Border.all(color: Colors.blueAccent, width: _lineWeight),
              boxShadow: const [
                BoxShadow(color: Colors.black38, blurRadius: 4),
              ],
            ),
          ),
        ),
      );
    }).toList();
  }
}

class _CropDimPainter extends CustomPainter {
  final Rect crop;

  _CropDimPainter(this.crop);

  @override
  void paint(Canvas canvas, Size size) {
    final outside = Path()..addRect(Offset.zero & size);
    final hole = Path()..addRect(crop);
    final dimmed = Path.combine(PathOperation.difference, outside, hole);
    canvas.drawPath(dimmed, Paint()..color = Colors.black54);
  }

  @override
  bool shouldRepaint(covariant _CropDimPainter oldDelegate) =>
      oldDelegate.crop != crop;
}

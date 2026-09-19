import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import '../../data/models/inknote_model.dart';
import '../../utils/image_manipulation_helper.dart';

class ImageTransformBox extends StatefulWidget {
  final ImageData imageData;
  final bool isSelected;
  final VoidCallback onTap;
  final Function(ImageData) onUpdate;
  final Function(ImageData) onDelete;
  final VoidCallback onSelectPaste;
  final Function(String action)? onImageAction;

  const ImageTransformBox({
    super.key,
    required this.imageData,
    required this.isSelected,
    required this.onTap,
    required this.onUpdate,
    required this.onDelete,
    required this.onSelectPaste,
    this.onImageAction,
  });

  @override
  State<ImageTransformBox> createState() => _ImageTransformBoxState();
}

class _ImageTransformBoxState extends State<ImageTransformBox> {
  static const double handleSize = 16.0;
  static const double rotationLineLength = 30.0;

  bool _isDragging = false;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: widget.imageData.x,
      top: widget.imageData.y,
      child: Transform.rotate(
        angle: widget.imageData.rotation,
        alignment: Alignment.center,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            // Image Content
            GestureDetector(
              onTap: widget.onTap,
              onPanStart: (details) {
                if (!widget.isSelected) {
                  widget
                      .onTap(); // Select it automatically when starting to drag
                }
                setState(() => _isDragging = true);
              },
              onPanUpdate: (details) {
                // To support rotated movement correctly, apply rotation matrix to delta
                final angle = widget.imageData.rotation;
                final dx =
                    details.delta.dx * cos(-angle) -
                    details.delta.dy * sin(-angle);
                final dy =
                    details.delta.dx * sin(-angle) +
                    details.delta.dy * cos(-angle);
                widget.imageData.x += dx;
                widget.imageData.y += dy;

                // Clamp horizontal position to prevent moving out of bounds
                widget.imageData.x = widget.imageData.x.clamp(
                  0.0,
                  (800.0 - widget.imageData.width).clamp(0.0, double.infinity),
                );

                widget.onUpdate(widget.imageData);
              },
              onPanEnd: (details) {
                setState(() => _isDragging = false);
                widget.onUpdate(widget.imageData);
              },
              child: Container(
                width: widget.imageData.width,
                height: widget.imageData.height,
                decoration: BoxDecoration(
                  border: widget.isSelected
                      ? Border.all(color: Colors.blueAccent, width: 2)
                      : null,
                ),
                child: Image.file(
                  File(widget.imageData.path),
                  fit: BoxFit.fill,
                ),
              ),
            ),

            // Handles & Controls (only if selected)
            if (widget.isSelected) ...[
              // Floating Menu (Positioned above)
              Positioned(
                top: -60,
                left: (widget.imageData.width - 240) / 2, // approximate center
                child: _buildFloatingMenu(context),
              ),

              // 8 Handles
              _buildResizeHandle(Alignment.topLeft),
              _buildResizeHandle(Alignment.topCenter),
              _buildResizeHandle(Alignment.topRight),
              _buildResizeHandle(Alignment.centerLeft),
              _buildResizeHandle(Alignment.centerRight),
              _buildResizeHandle(Alignment.bottomLeft),
              _buildResizeHandle(Alignment.bottomCenter),
              _buildResizeHandle(Alignment.bottomRight),

              // Rotation Handle
              Positioned(
                bottom: -rotationLineLength - handleSize / 2,
                left: widget.imageData.width / 2 - handleSize / 2,
                child: GestureDetector(
                  onPanUpdate: (details) {
                    final center = Offset(
                      widget.imageData.width / 2,
                      widget.imageData.height / 2,
                    );
                    final renderBox = context.findRenderObject() as RenderBox;
                    final localPosition = renderBox.globalToLocal(
                      details.globalPosition,
                    );
                    final angle = atan2(
                      localPosition.dy - center.dy,
                      localPosition.dx - center.dx,
                    );
                    // Angle of bottom-center is pi/2, so offset by -pi/2
                    widget.imageData.rotation = angle - pi / 2;
                    widget.onUpdate(widget.imageData);
                  },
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
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildResizeHandle(Alignment alignment) {
    double? left, top, right, bottom;

    if (alignment == Alignment.topLeft) {
      left = -handleSize / 2;
      top = -handleSize / 2;
    } else if (alignment == Alignment.topCenter) {
      left = widget.imageData.width / 2 - handleSize / 2;
      top = -handleSize / 2;
    } else if (alignment == Alignment.topRight) {
      right = -handleSize / 2;
      top = -handleSize / 2;
    } else if (alignment == Alignment.centerLeft) {
      left = -handleSize / 2;
      top = widget.imageData.height / 2 - handleSize / 2;
    } else if (alignment == Alignment.centerRight) {
      right = -handleSize / 2;
      top = widget.imageData.height / 2 - handleSize / 2;
    } else if (alignment == Alignment.bottomLeft) {
      left = -handleSize / 2;
      bottom = -handleSize / 2;
    } else if (alignment == Alignment.bottomCenter) {
      left = widget.imageData.width / 2 - handleSize / 2;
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
      child: GestureDetector(
        onPanUpdate: (details) {
          double dx = details.delta.dx;
          double dy = details.delta.dy;

          final aspectRatio = widget.imageData.width / widget.imageData.height;
          double newWidth = widget.imageData.width;
          double newHeight = widget.imageData.height;
          double xOffset = 0;
          double yOffset = 0;

          if (alignment == Alignment.bottomRight) {
            newWidth += dx;
            newHeight = newWidth / aspectRatio;
          } else if (alignment == Alignment.bottomLeft) {
            newWidth -= dx;
            newHeight = newWidth / aspectRatio;
            xOffset = widget.imageData.width - newWidth;
          } else if (alignment == Alignment.topRight) {
            newWidth += dx;
            newHeight = newWidth / aspectRatio;
            yOffset = widget.imageData.height - newHeight;
          } else if (alignment == Alignment.topLeft) {
            newWidth -= dx;
            newHeight = newWidth / aspectRatio;
            xOffset = widget.imageData.width - newWidth;
            yOffset = widget.imageData.height - newHeight;
          } else if (alignment == Alignment.centerRight) {
            newWidth += dx;
            newHeight = newWidth / aspectRatio;
            yOffset = (widget.imageData.height - newHeight) / 2;
          } else if (alignment == Alignment.centerLeft) {
            newWidth -= dx;
            newHeight = newWidth / aspectRatio;
            xOffset = widget.imageData.width - newWidth;
            yOffset = (widget.imageData.height - newHeight) / 2;
          } else if (alignment == Alignment.bottomCenter) {
            newHeight += dy;
            newWidth = newHeight * aspectRatio;
            xOffset = (widget.imageData.width - newWidth) / 2;
          } else if (alignment == Alignment.topCenter) {
            newHeight -= dy;
            newWidth = newHeight * aspectRatio;
            xOffset = (widget.imageData.width - newWidth) / 2;
            yOffset = widget.imageData.height - newHeight;
          }

          if (newWidth >= 50 && newHeight >= 50) {
            widget.imageData.width = newWidth;
            widget.imageData.height = newHeight;
            // Adjust x and y considering rotation for accurate movement
            final angle = widget.imageData.rotation;
            widget.imageData.x += xOffset * cos(-angle) - yOffset * sin(-angle);
            widget.imageData.y += xOffset * sin(-angle) + yOffset * cos(-angle);
            widget.onUpdate(widget.imageData);
          }
        },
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
      ),
    );
  }

  Widget _buildFloatingMenu(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xEE1E1E1E),
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [
          BoxShadow(color: Colors.black45, blurRadius: 6, offset: Offset(0, 3)),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _menuBtn(Icons.crop, 'Kırp', () => _showCropDialog(context)),
          _menuBtn(Icons.content_cut, 'Kes', () {
            ImageManipulationHelper.copyImage(widget.imageData);
            widget.onDelete(widget.imageData);
          }),
          _menuBtn(Icons.content_copy, 'Kopyala', () {
            ImageManipulationHelper.copyImage(widget.imageData);
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(const SnackBar(content: Text('Görsel kopyalandı')));
          }),
          if (ImageManipulationHelper.hasClipboardImage)
            _menuBtn(Icons.content_paste, 'Yapıştır', widget.onSelectPaste),
          _menuBtn(
            Icons.delete_outline,
            'Sil',
            () => widget.onDelete(widget.imageData),
          ),
        ],
      ),
    );
  }

  Widget _menuBtn(IconData icon, String tooltip, VoidCallback onPressed) {
    return IconButton(
      icon: Icon(icon, color: Colors.white, size: 20),
      tooltip: tooltip,
      onPressed: onPressed,
      constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
      padding: EdgeInsets.zero,
    );
  }

  void _showCropDialog(BuildContext context) {
    Rect cropRect = Rect.fromLTWH(
      0,
      0,
      widget.imageData.width,
      widget.imageData.height,
    );

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              contentPadding: const EdgeInsets.all(8),
              title: const Text('Görseli Kırp'),
              content: SizedBox(
                width: widget.imageData.width,
                height: widget.imageData.height,
                child: Stack(
                  children: [
                    Image.file(File(widget.imageData.path), fit: BoxFit.fill),
                    // Semi-transparent overlay outside crop rect
                    ColorFiltered(
                      colorFilter: const ColorFilter.mode(
                        Colors.black54,
                        BlendMode.srcOut,
                      ),
                      child: Stack(
                        children: [
                          Container(
                            decoration: const BoxDecoration(
                              color: Colors.transparent,
                            ),
                          ),
                          Positioned.fromRect(
                            rect: cropRect,
                            child: Container(color: Colors.black),
                          ),
                        ],
                      ),
                    ),
                    // Crop Handles (simplified to a draggable box)
                    Positioned.fromRect(
                      rect: cropRect,
                      child: GestureDetector(
                        onPanUpdate: (details) {
                          setDialogState(() {
                            // Bottom-right drag for simplicity in this minimal implementation
                            double newWidth =
                                (cropRect.width + details.delta.dx).clamp(
                                  50.0,
                                  widget.imageData.width - cropRect.left,
                                );
                            double newHeight =
                                (cropRect.height + details.delta.dy).clamp(
                                  50.0,
                                  widget.imageData.height - cropRect.top,
                                );
                            cropRect = Rect.fromLTWH(
                              cropRect.left,
                              cropRect.top,
                              newWidth,
                              newHeight,
                            );
                          });
                        },
                        child: Container(
                          decoration: BoxDecoration(
                            border: Border.all(color: Colors.white, width: 2),
                          ),
                          child: const Align(
                            alignment: Alignment.bottomRight,
                            child: Icon(Icons.open_with, color: Colors.white),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Vazgeç'),
                ),
                TextButton(
                  onPressed: () async {
                    Navigator.pop(ctx);
                    final newPath = await ImageManipulationHelper.cropImageFile(
                      widget.imageData.path,
                      cropRect,
                      Size(widget.imageData.width, widget.imageData.height),
                    );
                    widget.imageData.path = newPath;
                    widget.imageData.width = cropRect.width;
                    widget.imageData.height = cropRect.height;
                    widget.onUpdate(widget.imageData);
                  },
                  child: const Text('Kırp'),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

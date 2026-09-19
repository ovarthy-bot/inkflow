import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import '../../providers/note_providers.dart';
import '../../providers/settings_provider.dart';
import '../../data/models/inknote_model.dart' as model;
import 'package:pdfx/pdfx.dart';
import 'package:flutter/gestures.dart';
import 'image_transform_box.dart';
import '../../utils/image_manipulation_helper.dart';

class CanvasWidget extends ConsumerStatefulWidget {
  final bool isMinimal;
  final Color? overrideBackgroundColor;
  final void Function(model.ImageData? image)? onImageSelected;
  final void Function(String action, model.ImageData image)? onImageAction;

  const CanvasWidget({
    super.key,
    this.isMinimal = false,
    this.overrideBackgroundColor,
    this.onImageSelected,
    this.onImageAction,
  });

  @override
  ConsumerState<CanvasWidget> createState() => _CanvasWidgetState();
}

class _CanvasWidgetState extends ConsumerState<CanvasWidget> {
  model.Stroke? _currentStroke;
  final GlobalKey _canvasKey = GlobalKey();

  bool _isDrawing = false;
  final Set<int> _activeTouchPointers = <int>{};
  bool _multiTouchGesture = false;
  bool _isStylusActive = false;

  String _pullStatus = "none";
  double _viewportHeight = 1000.0;

  // Toolbar State
  bool _isTextMode = false;
  bool _isTextBold = false;
  String? _activeEditingTextId;
  final TextEditingController _textController = TextEditingController();
  final FocusNode _textFocusNode = FocusNode();
  bool _isEraserMode = false;
  bool _isHighlighterMode = false;
  bool _isBarrelEraserActive = false; // Tracks if barrel button is held
  bool _isSecondBtnHighlighter =
      false; // Tracks second pen button for highlighter

  String _debugPenState = "Waiting for pen..."; // For debugging Lenovo Pen

  double _strokeSize = 2.0;
  double _eraserSize = 20.0;
  Color _selectedColor = Colors.black;

  // Highlighter settings
  static const Color _highlighterColor = Color(
    0x66FFF200,
  ); // Translucent yellow; preserves PDF text
  static const double _highlighterSize = 18.0;

  // Undo/Redo State
  final List<model.Stroke> _undoHistory = [];

  // Colors available in the toolbar
  final List<Color> _colors = [Colors.black, Colors.green, Colors.red];

  static const _penChannel = MethodChannel('inkflow/pen_barrel');

  String? _currentPdfPath;
  List<Uint8List?> _pdfPages = [];
  bool _hasPdf = false;
  int _pdfPageCount = 1;

  String? _currentImagePath;
  bool _hasImage = false;

  String? _selectedImageId;
  bool _isManipulatingImage = false;

  final TransformationController _transformationController =
      TransformationController();
  bool _isZoomInitialized = false;

  @override
  void initState() {
    super.initState();
    _penChannel.setMethodCallHandler(_handlePenChannel);
  }

  void _initPdfController(String pdfPath) {
    if (!_hasPdf) {
      _hasPdf = true;
      _pdfPages = [];
      PdfDocument.openFile(pdfPath)
          .then((doc) async {
            if (mounted) {
              setState(() {
                _pdfPageCount = doc.pagesCount;
                _pdfPages = List.filled(doc.pagesCount, null);
              });
            }
            for (int i = 1; i <= doc.pagesCount; i++) {
              try {
                final page = await doc.getPage(i);
                final pageImage = await page.render(
                  width: page.width,
                  height: page.height,
                  format: PdfPageImageFormat.jpeg,
                );
                if (mounted && pageImage != null) {
                  setState(() {
                    _pdfPages[i - 1] = pageImage.bytes;
                  });
                }
                await page.close();
              } catch (e) {
                print("Error rendering page $i: $e");
              }
            }
            if (mounted) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                final width = MediaQuery.of(context).size.width;
                final scale = width / 800.0;
                _transformationController.value = Matrix4.identity()
                  ..scale(scale);
              });
            }
          })
          .catchError((_) {});
    }
  }

  void _initImage(String imagePath, model.InknoteModel activeNote) {
    _hasImage = true;
    _hasPdf = false;
    _pdfPages = [];
    final file = File(imagePath);
    if (!file.existsSync()) return;

    file
        .readAsBytes()
        .then((bytes) async {
          final decoded = await decodeImageFromList(bytes);
          if (mounted) {
            setState(() {
              _hasImage = true;
              final double scaledHeight =
                  (800.0 / decoded.width) * decoded.height;
              final int neededPages = (scaledHeight / 1131.0).ceil();
              if (neededPages > activeNote.pageCount) {
                activeNote.pageCount = neededPages;
              }
            });
            ref.read(notesProvider.notifier).updateNote(activeNote);
            WidgetsBinding.instance.addPostFrameCallback((_) {
              final width = MediaQuery.of(context).size.width;
              final scale = width / 800.0;
              _transformationController.value = Matrix4.identity()
                ..scale(scale);
            });
          }
        })
        .catchError((_) {});
  }

  @override
  void dispose() {
    if (_activeEditingTextId != null) {
      final activeNote = ref.read(activeNoteProvider);
      if (activeNote != null) {
        try {
          final currentText = activeNote.texts.firstWhere(
            (t) => t.id == _activeEditingTextId,
          );
          if (_textController.text.trim().isEmpty) {
            activeNote.texts.remove(currentText);
          } else {
            currentText.text = _textController.text;
          }
          activeNote.updatedAt = DateTime.now();
          ref.read(notesProvider.notifier).updateNote(activeNote);
        } catch (_) {}
      }
    }
    _textFocusNode.dispose();
    _transformationController.dispose();
    _penChannel.setMethodCallHandler(null);
    super.dispose();
  }

  Future<dynamic> _handlePenChannel(MethodCall call) async {
    if (call.method == 'penDebug') {
      final map = call.arguments as Map;
      final penFlags = map['penFlags'] as int;
      final ptrFlags = map['pointerFlags'] as int;
      final btnChange = map['buttonChange'] as int;
      final msg = map['message'] as int;
      print(
        '=== RAW PEN DEBUG === [msg:$msg] penFlags: 0x${penFlags.toRadixString(16)} | pointerFlags: 0x${ptrFlags.toRadixString(16)} | btnChange: $btnChange',
      );
    } else if (call.method == 'barrelButton') {
      final bool pressed = call.arguments as bool;
      setState(() {
        _isBarrelEraserActive = pressed;
        _debugPenState = "Barrel: $pressed (native)";
      });
      print('>>> NATIVE BARREL BUTTON: $pressed');
    } else if (call.method == 'secondButton') {
      final bool pressed = call.arguments as bool;
      print('>>> NATIVE SECOND BUTTON (Highlighter): $pressed');
      setState(() {
        _isSecondBtnHighlighter = pressed;
        _debugPenState = "Highlighter: $pressed";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final activeNote = ref.watch(activeNoteProvider);

    if (activeNote == null) {
      return const Center(
        child: Text('Select or create a note to start drawing'),
      );
    }

    if (activeNote.pdfPath != null && activeNote.pdfPath != _currentPdfPath) {
      _currentPdfPath = activeNote.pdfPath;
      _pdfPages = [];
      _hasPdf = false;
      _hasImage = false;
      _currentImagePath = null;
      _initPdfController(activeNote.pdfPath!);
    } else if (activeNote.pdfPath == null && _currentPdfPath != null) {
      _currentPdfPath = null;
      _hasPdf = false;
      _pdfPages = [];
    }

    if (activeNote.imagePath != null &&
        activeNote.imagePath != _currentImagePath) {
      _currentImagePath = activeNote.imagePath;
      _currentPdfPath = null;
      _hasPdf = false;
      _pdfPages = [];
      _initImage(activeNote.imagePath!, activeNote);
    } else if (activeNote.imagePath == null && _currentImagePath != null) {
      _currentImagePath = null;
      _hasImage = false;
    }

    final settings = ref.watch(settingsProvider);
    final isTouchDrawingEnabled = settings.isTouchDrawingEnabled;
    final canvasBackgroundColor =
        widget.overrideBackgroundColor ?? settings.backgroundColor;

    return Column(
      children: [
        if (!widget.isMinimal) ...[
          _buildToolbar(activeNote, canvasBackgroundColor),
          const Divider(height: 1),
        ],
        // Canvas Area
        Expanded(
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(
                LogicalKeyboardKey.keyZ,
                control: true,
              ): () =>
                  _undo(activeNote),
              const SingleActivator(
                LogicalKeyboardKey.keyY,
                control: true,
              ): () =>
                  _redo(activeNote),
              const SingleActivator(
                LogicalKeyboardKey.keyZ,
                control: true,
                shift: true,
              ): () =>
                  _redo(activeNote),
              const SingleActivator(
                LogicalKeyboardKey.keyS,
                control: true,
              ): () {
                ref.read(notesProvider.notifier).updateNote(activeNote);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Saved manually!'),
                    duration: Duration(seconds: 1),
                  ),
                );
              },
            },
            child: Focus(
              autofocus: true,
              child: Container(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                child: ClipRect(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      _viewportHeight = constraints.maxHeight;
                      final double viewportWidth = constraints.maxWidth;
                      // Base paper width: 800px always (desktop stretches to fill when wider)
                      final double paperWidth =
                          (viewportWidth >= 800 && !_hasPdf && !_hasImage)
                          ? viewportWidth
                          : 800.0;

                      // Minimum scale: canvas can never be narrower than the viewport
                      final double minScale = viewportWidth / paperWidth;

                      double canvasHeight =
                          1131.0 *
                          (_hasPdf ? _pdfPageCount : activeNote.pageCount);
                      if (!_hasPdf) {
                        final double minHeight = _viewportHeight / minScale;
                        if (canvasHeight < minHeight) {
                          canvasHeight = minHeight;
                        }
                      }

                      if (!_hasPdf && !_isZoomInitialized) {
                        _isZoomInitialized = true;
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (!mounted) return;
                          // Scale to fit-to-width. When paperWidth > viewportWidth (mobile),
                          // InteractiveViewer with constrained:false does NOT auto-center,
                          // so we compute the horizontal offset manually.
                          final double scaledWidth = paperWidth * minScale;
                          final double centerTx =
                              (viewportWidth - scaledWidth) / 2.0;
                          _transformationController.value = Matrix4.identity()
                            ..scale(minScale, minScale, 1.0)
                            ..setTranslationRaw(centerTx, 0.0, 0.0);
                        });
                      }

                      return Stack(
                        children: [
                          Positioned.fill(
                            child: InteractiveViewer(
                              // Use topLeft so we can manually control centering via transformation matrix
                              alignment: Alignment.topLeft,
                              clipBehavior: Clip.none,
                              transformationController:
                                  _transformationController,
                              minScale: minScale,
                              maxScale: 20.0,
                              // Lock left, top, and right to prevent scrolling outside the page bounds.
                              // Allow only bottom margin for the "pull-to-add-page" gesture.
                              boundaryMargin: const EdgeInsets.only(
                                bottom: 300.0, // allow scrolling past bottom
                              ),
                              onInteractionUpdate: (details) {
                                if (_hasPdf) return;

                                final Matrix4 m =
                                    _transformationController.value;
                                final double scale = m.entry(0, 0);
                                double tx = m.entry(0, 3);
                                double ty = m.entry(1, 3);

                                // The InteractiveViewer naturally clamps to boundaryMargin,
                                // but we calculate unscaledOverscroll to trigger pull-to-add.
                                final double scaledHeight =
                                    canvasHeight * scale;
                                double normalMinTy =
                                    _viewportHeight - scaledHeight;
                                if (normalMinTy > 0) normalMinTy = 0;
                                final double unscaledOverscroll =
                                    (normalMinTy - ty) / scale;

                                if (unscaledOverscroll > 0) {
                                  if (unscaledOverscroll >= 100.0) {
                                    if (_pullStatus != "release") {
                                      HapticFeedback.mediumImpact();
                                      setState(() => _pullStatus = "release");
                                    }
                                  } else {
                                    if (_pullStatus != "pull") {
                                      HapticFeedback.lightImpact();
                                      setState(() => _pullStatus = "pull");
                                    }
                                  }
                                } else {
                                  if (_pullStatus != "none") {
                                    setState(() => _pullStatus = "none");
                                  }
                                }
                              },
                              onInteractionEnd: (details) {
                                if (_pullStatus == "release") {
                                  HapticFeedback.heavyImpact();
                                  setState(() {
                                    activeNote.pageCount += 1;
                                    _pullStatus = "none";
                                  });
                                  ref
                                      .read(notesProvider.notifier)
                                      .updateNote(activeNote);
                                } else {
                                  if (_pullStatus != "none") {
                                    setState(() => _pullStatus = "none");
                                  }
                                }
                              },
                              // Disable pan while actively drawing to prevent the
                              // canvas from drifting during stroke input.
                              panEnabled:
                                  !_isDrawing &&
                                  !isTouchDrawingEnabled &&
                                  !_isManipulatingImage,
                              scaleEnabled:
                                  !_isDrawing && !_isManipulatingImage,
                              constrained: false,
                              child: Container(
                                width: paperWidth,
                                height: canvasHeight,
                                color: Theme.of(
                                  context,
                                ).colorScheme.surfaceContainerHighest,
                                child: Stack(
                                  alignment: Alignment.topLeft,
                                  children: [
                                    Container(
                                      width: paperWidth,
                                      height: canvasHeight,
                                      color: canvasBackgroundColor,
                                      child: Stack(
                                        children: [
                                          // 0. PDF Background Layer
                                          if (_hasPdf && _pdfPages.isNotEmpty)
                                            Positioned.fill(
                                              child: IgnorePointer(
                                                child: Column(
                                                  children: _pdfPages
                                                      .map(
                                                        (bytes) => Expanded(
                                                          child: SizedBox(
                                                            width:
                                                                double.infinity,
                                                            child: bytes != null
                                                                ? Image.memory(
                                                                    bytes,
                                                                    fit: BoxFit
                                                                        .fill,
                                                                  )
                                                                : const SizedBox(),
                                                          ),
                                                        ),
                                                      )
                                                      .toList(),
                                                ),
                                              ),
                                            ),
                                          // 0.1 Images Layer
                                          ...activeNote.images.map((img) {
                                            return ImageTransformBox(
                                              imageData: img,
                                              isSelected:
                                                  _selectedImageId == img.id,
                                              onTap: () {
                                                setState(() {
                                                  _selectedImageId = img.id;
                                                  _isManipulatingImage = true;
                                                });
                                                widget.onImageSelected?.call(
                                                  img,
                                                );
                                              },
                                              onUpdate: (updatedImg) {
                                                setState(() {
                                                  final idx = activeNote.images
                                                      .indexWhere(
                                                        (i) =>
                                                            i.id ==
                                                            updatedImg.id,
                                                      );
                                                  if (idx != -1)
                                                    activeNote.images[idx] =
                                                        updatedImg;
                                                });
                                                ref
                                                    .read(
                                                      notesProvider.notifier,
                                                    )
                                                    .updateNote(activeNote);
                                              },
                                              onDelete: (delImg) {
                                                setState(() {
                                                  activeNote.images.removeWhere(
                                                    (i) => i.id == delImg.id,
                                                  );
                                                  if (_selectedImageId ==
                                                      delImg.id) {
                                                    _selectedImageId = null;
                                                    _isManipulatingImage =
                                                        false;
                                                  }
                                                });
                                                ref
                                                    .read(
                                                      notesProvider.notifier,
                                                    )
                                                    .updateNote(activeNote);
                                                widget.onImageSelected?.call(
                                                  null,
                                                );
                                              },
                                              onSelectPaste: () {
                                                final pasted =
                                                    ImageManipulationHelper.pasteImage(
                                                      Offset(
                                                        img.x + 20,
                                                        img.y + 20,
                                                      ),
                                                    );
                                                if (pasted != null) {
                                                  setState(() {
                                                    activeNote.images.add(
                                                      pasted,
                                                    );
                                                  });
                                                  ref
                                                      .read(
                                                        notesProvider.notifier,
                                                      )
                                                      .updateNote(activeNote);
                                                }
                                              },
                                              onImageAction: (action) {
                                                widget.onImageAction?.call(
                                                  action,
                                                  img,
                                                );
                                              },
                                            );
                                          }),
                                          // 0.5. Watermark Layer
                                          if (!_hasPdf && !_hasImage)
                                            Positioned.fill(
                                              child: IgnorePointer(
                                                child: Stack(
                                                  children: List.generate(
                                                    activeNote.pageCount,
                                                    (index) {
                                                      return Positioned(
                                                        bottom:
                                                            canvasHeight -
                                                            (1131.0 *
                                                                (index + 1)) +
                                                            20,
                                                        right: 30,
                                                        child: Text(
                                                          'Sayfa ${index + 1}',
                                                          style: TextStyle(
                                                            fontSize: 48,
                                                            fontWeight:
                                                                FontWeight.bold,
                                                            color:
                                                                (canvasBackgroundColor ==
                                                                            Colors.black
                                                                        ? Colors
                                                                              .white
                                                                        : Colors
                                                                              .black)
                                                                    .withValues(
                                                                      alpha:
                                                                          0.1,
                                                                    ),
                                                          ),
                                                        ),
                                                      );
                                                    },
                                                  ),
                                                ),
                                              ),
                                            ),
                                          // 1. Background Grid Layer
                                          Positioned.fill(
                                            child: RepaintBoundary(
                                              child: CustomPaint(
                                                painter: GridPainter(
                                                  gridColor:
                                                      canvasBackgroundColor ==
                                                          Colors.black
                                                      ? Colors.white12
                                                      : Colors.black12,
                                                ),
                                              ),
                                            ),
                                          ),
                                          // 2. Drawing Layer
                                          Positioned.fill(
                                            child: RepaintBoundary(
                                              child: Listener(
                                                behavior:
                                                    HitTestBehavior.translucent,
                                                onPointerDown: (event) {
                                                  // Only process image hit testing for touches, not stylus. Stylus always draws.
                                                  bool hitImage = false;
                                                  if (event.kind ==
                                                      PointerDeviceKind.touch) {
                                                    // Simple bounds check for currently selected image first (including handles/padding)
                                                    if (_selectedImageId !=
                                                        null) {
                                                      final selImg = activeNote
                                                          .images
                                                          .where(
                                                            (i) =>
                                                                i.id ==
                                                                _selectedImageId,
                                                          )
                                                          .firstOrNull;
                                                      if (selImg != null) {
                                                        // Bounding box + padding for handles (approx 30px)
                                                        final rect =
                                                            Rect.fromLTWH(
                                                              selImg.x - 30,
                                                              selImg.y - 60,
                                                              selImg.width + 60,
                                                              selImg.height +
                                                                  120,
                                                            );
                                                        if (rect.contains(
                                                          event.localPosition,
                                                        )) {
                                                          hitImage = true;
                                                        }
                                                      }
                                                    }
                                                    // Check other images if not hit yet
                                                    if (!hitImage) {
                                                      for (final img
                                                          in activeNote
                                                              .images) {
                                                        final rect =
                                                            Rect.fromLTWH(
                                                              img.x,
                                                              img.y,
                                                              img.width,
                                                              img.height,
                                                            );
                                                        if (rect.contains(
                                                          event.localPosition,
                                                        )) {
                                                          hitImage = true;
                                                          break;
                                                        }
                                                      }
                                                    }
                                                  }

                                                  if (!hitImage &&
                                                      _selectedImageId !=
                                                          null) {
                                                    setState(() {
                                                      _selectedImageId = null;
                                                      _isManipulatingImage =
                                                          false;
                                                    });
                                                    widget.onImageSelected
                                                        ?.call(null);
                                                  }

                                                  if (hitImage)
                                                    return; // Let ImageTransformBox handle it

                                                  if (event.kind ==
                                                      PointerDeviceKind.touch) {
                                                    _activeTouchPointers.add(
                                                      event.pointer,
                                                    );
                                                    if (_activeTouchPointers
                                                            .length >=
                                                        2) {
                                                      _multiTouchGesture = true;
                                                      _currentStroke = null;
                                                      return;
                                                    }
                                                  }

                                                  if (event.kind ==
                                                          PointerDeviceKind
                                                              .stylus ||
                                                      event.kind ==
                                                          PointerDeviceKind
                                                              .invertedStylus) {
                                                    if (!_isStylusActive) {
                                                      setState(
                                                        () => _isStylusActive =
                                                            true,
                                                      );
                                                    }
                                                  }

                                                  if (_activeEditingTextId !=
                                                      null) {
                                                    return;
                                                  } else if (_isTextMode) {
                                                    _createNewText(
                                                      event.localPosition,
                                                      activeNote,
                                                    );
                                                    return;
                                                  }

                                                  if (_isTextMode) return;
                                                  _onPointerDown(
                                                    event,
                                                    activeNote,
                                                  );
                                                },
                                                onPointerMove: (event) {
                                                  if (_multiTouchGesture) {
                                                    return;
                                                  }
                                                  if (!_shouldDraw(event)) {
                                                    return;
                                                  }
                                                  _onPointerMove(
                                                    event,
                                                    activeNote,
                                                  );
                                                },
                                                onPointerUp: (event) {
                                                  if (event.kind ==
                                                      PointerDeviceKind.touch) {
                                                    _activeTouchPointers.remove(
                                                      event.pointer,
                                                    );
                                                    if (_activeTouchPointers
                                                        .isEmpty) {
                                                      _multiTouchGesture =
                                                          false;
                                                    }
                                                  } else if (event.kind ==
                                                          PointerDeviceKind
                                                              .stylus ||
                                                      event.kind ==
                                                          PointerDeviceKind
                                                              .invertedStylus) {
                                                    if (_isStylusActive) {
                                                      setState(
                                                        () => _isStylusActive =
                                                            false,
                                                      );
                                                    }
                                                  }
                                                  if (_multiTouchGesture) {
                                                    return;
                                                  }
                                                  _onPointerUp(
                                                    event,
                                                    activeNote,
                                                  );
                                                },
                                                onPointerCancel: (event) {
                                                  if (event.kind ==
                                                      PointerDeviceKind.touch) {
                                                    _activeTouchPointers.remove(
                                                      event.pointer,
                                                    );
                                                    if (_activeTouchPointers
                                                        .isEmpty) {
                                                      _multiTouchGesture =
                                                          false;
                                                    }
                                                  } else if (event.kind ==
                                                          PointerDeviceKind
                                                              .stylus ||
                                                      event.kind ==
                                                          PointerDeviceKind
                                                              .invertedStylus) {
                                                    if (_isStylusActive) {
                                                      setState(
                                                        () => _isStylusActive =
                                                            false,
                                                      );
                                                    }
                                                  }
                                                  if (_multiTouchGesture) {
                                                    return;
                                                  }
                                                  _onPointerUp(
                                                    event,
                                                    activeNote,
                                                  );
                                                },
                                                onPointerSignal: (event) {},
                                                child: Container(
                                                  key: _canvasKey,
                                                  color: Colors.transparent,
                                                  width: double.infinity,
                                                  height: double.infinity,
                                                  child: CustomPaint(
                                                    painter: StrokePainter(
                                                      strokes:
                                                          activeNote.strokes,
                                                      currentStroke:
                                                          _currentStroke,
                                                      backgroundColor:
                                                          canvasBackgroundColor,
                                                      hasPdf: _hasPdf,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),

                                          // 3. Text Layer
                                          _buildTextOverlays(
                                            activeNote,
                                            canvasBackgroundColor,
                                            800.0,
                                            _hasPdf,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),

                          // Pull-to-add Indicator
                          if (_pullStatus != "none")
                            Positioned(
                              bottom: 40,
                              left: 0,
                              right: 0,
                              child: Center(
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 200),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 24,
                                    vertical: 12,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _pullStatus == "release"
                                        ? Colors.blueAccent
                                        : Colors.black54,
                                    borderRadius: BorderRadius.circular(30),
                                    boxShadow: const [
                                      BoxShadow(
                                        color: Colors.black26,
                                        blurRadius: 10,
                                        offset: Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        _pullStatus == "release"
                                            ? Icons.check_circle_outline
                                            : Icons.arrow_downward,
                                        color: Colors.white,
                                        size: 24,
                                      ),
                                      const SizedBox(width: 12),
                                      Text(
                                        _pullStatus == "release"
                                            ? "Sayfa eklemek için bırakın"
                                            : "Yeni sayfa için kaydırın...",
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 16,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTextOverlays(
    model.InknoteModel activeNote,
    Color canvasBackgroundColor,
    double actualCanvasWidth,
    bool hasPdf,
  ) {
    return Positioned.fill(
      child: Stack(
        clipBehavior: Clip.none,
        children: activeNote.texts.map((textData) {
          final isEditing = textData.id == _activeEditingTextId;

          return Positioned(
            left: textData.x,
            top: textData.y,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onPanUpdate: isEditing
                  ? null
                  : (details) {
                      setState(() {
                        textData.x += details.delta.dx;
                        textData.y += details.delta.dy;

                        // Clamp horizontal position
                        // Assume a rough max text width of 200 for clamping if it's very long
                        textData.x = textData.x.clamp(0.0, 750.0);

                        activeNote.updatedAt = DateTime.now();
                      });
                      ref.read(notesProvider.notifier).updateNote(activeNote);
                    },
              onTap: isEditing
                  ? null
                  : () {
                      setState(() {
                        _activeEditingTextId = textData.id;
                        _textController.text = textData.text;
                      });
                      _focusTextNode();
                    },
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: actualCanvasWidth - textData.x - 16 > 0
                      ? actualCanvasWidth - textData.x - 16
                      : actualCanvasWidth,
                ),
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: const BoxDecoration(
                    border: Border.fromBorderSide(
                      BorderSide(color: Colors.transparent),
                    ),
                  ),
                  child: isEditing
                      ? TapRegion(
                          onTapOutside: (_) {
                            try {
                              final currentText = activeNote.texts.firstWhere(
                                (t) => t.id == _activeEditingTextId,
                              );
                              if (_textController.text.trim().isEmpty) {
                                activeNote.texts.remove(currentText);
                              } else {
                                currentText.text = _textController.text;
                              }
                              setState(() {
                                _activeEditingTextId = null;
                                activeNote.updatedAt = DateTime.now();
                              });
                              ref
                                  .read(notesProvider.notifier)
                                  .updateNote(activeNote);
                            } catch (_) {}
                          },
                          child: TextField(
                            controller: _textController,
                            focusNode: _textFocusNode,
                            autofocus: true,
                            maxLines: null,
                            keyboardType: TextInputType.multiline,
                            style: TextStyle(
                              fontFamily: 'Calibri',
                              fontWeight: textData.isBold
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                              fontSize: _getVisualFontSize(textData.fontSize),
                              color:
                                  (!hasPdf &&
                                      canvasBackgroundColor == Colors.black &&
                                      textData.colorValue ==
                                          Colors.black.toARGB32())
                                  ? Colors.white
                                  : Color(textData.colorValue),
                            ),
                            decoration: const InputDecoration(
                              border: InputBorder.none,
                              isDense: true,
                              contentPadding: EdgeInsets.zero,
                            ),
                            onChanged: (value) {
                              setState(() {
                                textData.text = value;
                                activeNote.updatedAt = DateTime.now();
                              });
                              ref
                                  .read(notesProvider.notifier)
                                  .updateNote(activeNote);
                            },
                            onSubmitted: (value) {
                              setState(() {
                                if (value.trim().isEmpty) {
                                  activeNote.texts.remove(textData);
                                } else {
                                  textData.text = value;
                                }
                                _activeEditingTextId = null;
                                activeNote.updatedAt = DateTime.now();
                              });
                              ref
                                  .read(notesProvider.notifier)
                                  .updateNote(activeNote);
                            },
                          ),
                        )
                      : Text(
                          textData.text,
                          style: TextStyle(
                            fontFamily: 'Calibri',
                            fontWeight: textData.isBold
                                ? FontWeight.bold
                                : FontWeight.normal,
                            fontSize: _getVisualFontSize(textData.fontSize),
                            color:
                                (!hasPdf &&
                                    canvasBackgroundColor == Colors.black &&
                                    textData.colorValue ==
                                        Colors.black.toARGB32())
                                ? Colors.white
                                : Color(textData.colorValue),
                          ),
                        ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  /// Modelde gerçek font boyutu 12 pt (Calibri 12) olarak saklanır.
  /// 800px genişliğindeki sanal tuvalde ve mobil ekran ölçeklemesinde
  /// metnin rahat ve belirgin okunabilmesi için görsel tasarım boyutu ölçeklendirilir.
  double _getVisualFontSize(double modelFontSize) {
    if (modelFontSize <= 14.0) {
      return modelFontSize * 3.0; // 12.0 * 3.0 = 36.0 px
    }
    return 36.0;
  }

  void _focusTextNode() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _textFocusNode.requestFocus();
    });
  }

  void _createNewText(Offset position, model.InknoteModel activeNote) {
    final newText = model.TextData(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      text: "",
      x: position.dx,
      y: position.dy,
      colorValue: _selectedColor.toARGB32(),
      fontSize: 12.0, // Gerçekte Calibri 12 boyutunda
      isBold: _isTextBold,
    );
    setState(() {
      activeNote.texts.add(newText);
      _activeEditingTextId = newText.id;
      _textController.text = "";
    });
    _focusTextNode();
  }

  Widget _buildToolbar(
    model.InknoteModel activeNote,
    Color canvasBackgroundColor,
  ) {
    final theme = Theme.of(context);

    return Container(
      color: theme.colorScheme.surface,
      height: 56.0,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16.0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Color Picker
            ..._colors.map(
              (color) => GestureDetector(
                onTap: () => setState(() {
                  _selectedColor = color;
                  _isEraserMode = false;
                  _isHighlighterMode = false;
                }),
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 6),
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                    border:
                        _selectedColor == color &&
                            !_isEraserMode &&
                            !_isHighlighterMode
                        ? Border.all(color: theme.colorScheme.primary, width: 3)
                        : Border.all(
                            color: theme.colorScheme.outlineVariant,
                            width: 1,
                          ),
                  ),
                ),
              ),
            ),

            // 4. Palette Icon for custom color
            GestureDetector(
              onTap: () {
                showDialog(
                  context: context,
                  builder: (context) {
                    return AlertDialog(
                      title: const Text('Renk Seç'),
                      content: Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: Colors.primaries.map((color) {
                          return GestureDetector(
                            onTap: () {
                              setState(() {
                                _selectedColor = color;
                                _isEraserMode = false;
                                _isHighlighterMode = false;
                              });
                              Navigator.pop(context);
                            },
                            child: Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: color,
                                shape: BoxShape.circle,
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    );
                  },
                );
              },
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 6),
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border:
                      !_colors.contains(_selectedColor) &&
                          !_isEraserMode &&
                          !_isHighlighterMode
                      ? Border.all(color: theme.colorScheme.primary, width: 3)
                      : Border.all(
                          color: theme.colorScheme.outlineVariant,
                          width: 1,
                        ),
                ),
                child: const Icon(Icons.palette, size: 16),
              ),
            ),

            const SizedBox(width: 24),

            // Highlighter Toggle
            IconButton(
              icon: const Icon(Icons.border_color_rounded),
              color: (_isHighlighterMode || _isSecondBtnHighlighter)
                  ? Colors.yellowAccent
                  : Colors.yellow.withValues(alpha: 0.5),
              tooltip: 'Highlighter',
              onPressed: () => setState(() {
                _isHighlighterMode = !_isHighlighterMode;
                _isEraserMode = false;
              }),
            ),

            const SizedBox(width: 8),

            // Eraser Toggle
            IconButton(
              icon: EraserIconWidget(
                color: (_isEraserMode || _isBarrelEraserActive)
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
              ),
              tooltip: 'Eraser',
              onPressed: () => setState(() {
                _isEraserMode = !_isEraserMode;
                _isHighlighterMode = false;
              }),
            ),

            const SizedBox(width: 8),

            // Text Toggle
            IconButton(
              icon: const Icon(Icons.text_fields),
              color: _isTextMode
                  ? theme.colorScheme.primary
                  : theme.colorScheme.onSurfaceVariant,
              tooltip: 'Metin Aracı (Text)',
              onPressed: () => setState(() {
                _isTextMode = !_isTextMode;
                _isEraserMode = false;
                _isHighlighterMode = false;
              }),
            ),

            // Bold Toggle
            if (_isTextMode || _activeEditingTextId != null)
              IconButton(
                icon: const Icon(Icons.format_bold),
                color:
                    _isTextBold ||
                        (activeNote.texts
                                .where((t) => t.id == _activeEditingTextId)
                                .firstOrNull
                                ?.isBold ??
                            false)
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
                tooltip: 'Kalın Yazı',
                onPressed: () {
                  setState(() {
                    if (_activeEditingTextId != null) {
                      final text = activeNote.texts.firstWhere(
                        (t) => t.id == _activeEditingTextId,
                      );
                      text.isBold = !text.isBold;
                      activeNote.updatedAt = DateTime.now();
                      ref.read(notesProvider.notifier).updateNote(activeNote);
                    } else {
                      _isTextBold = !_isTextBold;
                    }
                  });
                },
              ),

            const SizedBox(width: 24),

            // Thickness Selector
            PopupMenuButton<double>(
              icon: Icon(
                Icons.line_weight,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              tooltip: 'Çizgi Kalınlığı',
              initialValue: _strokeSize,
              onSelected: (val) => setState(() => _strokeSize = val),
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: 2.0,
                  child: Center(
                    child: Container(
                      width: 40,
                      height: 2.0,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                PopupMenuItem(
                  value: 5.0,
                  child: Center(
                    child: Container(
                      width: 40,
                      height: 5.0,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                PopupMenuItem(
                  value: 10.0,
                  child: Center(
                    child: Container(
                      width: 40,
                      height: 10.0,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),

            const SizedBox(width: 8),

            // Eraser Thickness Selector
            PopupMenuButton<double>(
              icon: const Icon(Icons.rectangle_outlined, color: Colors.grey),
              tooltip: 'Silgi Kalınlığı',
              initialValue: _eraserSize,
              onSelected: (val) => setState(() => _eraserSize = val),
              itemBuilder: (context) => [
                const PopupMenuItem(
                  value: 10.0,
                  child: Center(
                    child: Icon(
                      Icons.crop_square,
                      size: 10,
                      color: Colors.grey,
                    ),
                  ),
                ),
                const PopupMenuItem(
                  value: 20.0,
                  child: Center(
                    child: Icon(
                      Icons.crop_square,
                      size: 20,
                      color: Colors.grey,
                    ),
                  ),
                ),
                const PopupMenuItem(
                  value: 40.0,
                  child: Center(
                    child: Icon(
                      Icons.crop_square,
                      size: 40,
                      color: Colors.grey,
                    ),
                  ),
                ),
              ],
            ),

            const SizedBox(width: 16),

            // Undo / Redo (Moved to end)
            IconButton(
              icon: const Icon(Icons.undo),
              color: theme.colorScheme.onSurfaceVariant,
              onPressed: activeNote.strokes.isEmpty
                  ? null
                  : () => _undo(activeNote),
              tooltip: 'Undo',
            ),
            IconButton(
              icon: const Icon(Icons.redo),
              color: theme.colorScheme.onSurfaceVariant,
              onPressed: _undoHistory.isEmpty ? null : () => _redo(activeNote),
              tooltip: 'Redo',
            ),

            // Delete last page (only show if more than 1 page)
            if (activeNote.pageCount > 1) ...[
              const SizedBox(width: 4),
              IconButton(
                icon: const Icon(Icons.delete_sweep_outlined),
                color: theme.colorScheme.error,
                tooltip: 'Son sayfayı sil',
                onPressed: () async {
                  final confirmed = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('Son sayfayı sil'),
                      content: const Text(
                        'Son sayfa silinecek. Bu işlem geri alınamaz.',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: const Text('Vazgeç'),
                        ),
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          style: TextButton.styleFrom(
                            foregroundColor: theme.colorScheme.error,
                          ),
                          child: const Text('Sil'),
                        ),
                      ],
                    ),
                  );
                  if (confirmed == true) {
                    setState(() {
                      // Remove strokes that belong to the last page
                      final lastPageTop = 1131.0 * (activeNote.pageCount - 1);
                      activeNote.strokes.removeWhere((s) {
                        if (s.points.isEmpty) return false;
                        return s.points.any((p) => p.y >= lastPageTop);
                      });
                      // Remove texts on the last page
                      activeNote.texts.removeWhere((t) => t.y >= lastPageTop);
                      activeNote.pageCount -= 1;
                      activeNote.updatedAt = DateTime.now();
                    });
                    ref.read(notesProvider.notifier).updateNote(activeNote);
                  }
                },
              ),
            ],

            const SizedBox(width: 24),
          ],
        ),
      ),
    );
  }

  void _undo(model.InknoteModel activeNote) {
    if (activeNote.strokes.isNotEmpty) {
      setState(() {
        _undoHistory.add(activeNote.strokes.removeLast());
        activeNote.updatedAt = DateTime.now();
      });
      ref.read(notesProvider.notifier).updateNote(activeNote);
    }
  }

  void _redo(model.InknoteModel activeNote) {
    if (_undoHistory.isNotEmpty) {
      setState(() {
        activeNote.strokes.add(_undoHistory.removeLast());
        activeNote.updatedAt = DateTime.now();
      });
      ref.read(notesProvider.notifier).updateNote(activeNote);
    }
  }

  double _normalizePressure(PointerEvent event) {
    if (event.kind != PointerDeviceKind.stylus) return 1.0;

    double p = event.pressure;
    double pMax = event.pressureMax;

    // Windows donanımlarında bazen pressure 1024, 2048 gibi normalize edilmemiş gelebiliyor.
    if (pMax > 1.0) {
      p = p / pMax;
    } else if (p > 100) {
      // pMax hatalıysa ve p çok büyükse manuel normalize et
      p = p / 1024;
    }

    // Devasa daireleri önlemek için güvenli bir aralığa kelepçele (0.0 - 2.0)
    return p.clamp(0.0, 2.0);
  }

  bool _isBarrelEraserPressed(PointerEvent event) {
    // 1. Inverted Stylus (Kalemin arka fiziksel silgisi)
    if (event.kind == PointerDeviceKind.invertedStylus) return true;

    // 2. Buton Bitmask Kontrolleri (MPP, Wacom, S-Pen vb.)
    // kSecondaryButton: Genelde sağ tık / 1. yan tuş
    // kTertiaryButton: Orta tık / 2. yan tuş
    final bool isSecondary = (event.buttons & kSecondaryButton) != 0;
    final bool isTertiary = (event.buttons & kTertiaryButton) != 0;

    // 3. Güvenlik Ağı: Primary (1) haricindeki herhangi bir tuşa basılmışsa
    final bool hasOtherButtons = event.buttons > kPrimaryButton;

    return isSecondary || isTertiary || hasOtherButtons;
  }

  void _onPointerDown(PointerEvent event, model.InknoteModel activeNote) {
    if (_multiTouchGesture) return;
    if (!_shouldDraw(event)) return;

    // Barrel button detection: combine native Windows channel + Dart-side fallback
    final bool dartBarrel = _isBarrelEraserPressed(event);
    final bool effectiveEraser =
        _isEraserMode || _isBarrelEraserActive || dartBarrel;
    final bool effectiveHighlighter =
        _isHighlighterMode || _isSecondBtnHighlighter;

    final RenderBox? renderBox =
        _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null) return;
    final offset = renderBox.globalToLocal(event.position);
    final pressure = _normalizePressure(event);
    final clampedX = offset.dx.clamp(0.0, 800.0);
    final clampedY = offset.dy;

    // Determine color and size based on active mode
    final int strokeColor;
    final double strokeSize;
    if (effectiveEraser) {
      strokeColor = _selectedColor.toARGB32();
      strokeSize = _eraserSize;
    } else if (effectiveHighlighter) {
      strokeColor = _highlighterColor.toARGB32();
      strokeSize = _highlighterSize;
    } else {
      strokeColor = _selectedColor.toARGB32();
      strokeSize = _strokeSize;
    }

    setState(() {
      _isDrawing = true;
      _debugPenState =
          "Down: eraser=$effectiveEraser, hl=$effectiveHighlighter";

      String finalStrokeColor = '#000000';
      if (effectiveEraser) {
        finalStrokeColor = '#00000000';
      } else if (effectiveHighlighter) {
        finalStrokeColor = '#66FFF200';
      } else {
        finalStrokeColor = '#${strokeColor.toRadixString(16).padLeft(8, '0')}';
      }

      _currentStroke = model.Stroke(
        points: [model.Point(clampedX, clampedY)],
        pressure: [pressure],
        color: finalStrokeColor,
        strokeWidth: strokeSize,
      );
      // Clear redo history when new stroke starts
      _undoHistory.clear();
    });
  }

  void _onPointerMove(PointerEvent event, model.InknoteModel activeNote) {
    if (_multiTouchGesture) return;
    if (_currentStroke == null) return;

    final RenderBox? renderBox =
        _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null) return;
    final offset = renderBox.globalToLocal(event.position);
    final pressure = _normalizePressure(event);
    final clampedX = offset.dx.clamp(0.0, 800.0);
    final clampedY = offset.dy;

    setState(() {
      _debugPenState =
          "Move: buttons=${event.buttons}, kind=${event.kind.name}";
      _currentStroke!.points.add(model.Point(clampedX, clampedY));
      _currentStroke!.pressure.add(pressure);
    });
  }

  void _onPointerUp(PointerEvent event, model.InknoteModel activeNote) {
    if (_currentStroke == null) {
      if (_isBarrelEraserActive) {
        setState(() {
          _isBarrelEraserActive = false;
          _isDrawing = false;
        });
      } else {
        setState(() => _isDrawing = false);
      }
      return;
    }

    setState(() {
      activeNote.strokes.add(_currentStroke!);
      activeNote.updatedAt = DateTime.now();
      _currentStroke = null;
      _isBarrelEraserActive = false; // Reset barrel flag
      _isDrawing = false;
    });

    ref.read(notesProvider.notifier).updateNote(activeNote);
  }

  bool _shouldDraw(PointerEvent event) {
    // Stylus kalemler her zaman çizebilir
    if (event.kind == PointerDeviceKind.stylus) return true;
    if (event.kind == PointerDeviceKind.invertedStylus) return true;

    final isTouchEnabled = ref.read(settingsProvider).isTouchDrawingEnabled;
    // Parmak dokunuşu - sadece toggle açıksa
    if (event.kind == PointerDeviceKind.touch && isTouchEnabled) return true;

    // Mouse eventleri - iki durum var:
    if (event.kind == PointerDeviceKind.mouse) {
      // a) Normal sol tık (Primary button = 1): sadece toggle açıksa izin ver
      if (isTouchEnabled) return true;

      // b) MPP kalem yan tuşu: Windows, Lenovo/Asus kalem tuşlarını
      //    mouse sağ tık (buttons=2) veya orta tık (buttons=4) olarak çevirir.
      //    Bu durumda toggle kapalı olsa bile çizime (silgi olarak) izin ver.
      if (event.buttons > kPrimaryButton) return true;
    }

    return false;
  }
}

class StrokePainter extends CustomPainter {
  final List<model.Stroke> strokes;
  final List<model.TextData>? texts;
  final model.Stroke? currentStroke;
  final Color backgroundColor;
  final bool hasPdf;

  StrokePainter({
    required this.strokes,
    this.texts,
    this.currentStroke,
    this.backgroundColor = Colors.white,
    this.hasPdf = false,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // We must use a saveLayer if we have erasers, so they erase only drawings and not the background grid.
    canvas.saveLayer(Rect.fromLTWH(0, 0, size.width, size.height), Paint());

    for (final stroke in strokes) {
      _paintStroke(canvas, stroke);
    }

    if (currentStroke != null) {
      _paintStroke(canvas, currentStroke!);
    }

    if (texts != null) {
      for (final textData in texts!) {
        _paintText(canvas, textData);
      }
    }

    canvas.restore();
  }

  void _paintText(Canvas canvas, model.TextData textData) {
    if (textData.text.trim().isEmpty) return;

    Color finalColor = Color(textData.colorValue);
    if (!hasPdf &&
        backgroundColor == Colors.black &&
        finalColor == Colors.black) {
      finalColor = Colors.white;
    }

    final textSpan = TextSpan(
      text: textData.text,
      style: TextStyle(
        fontFamily: 'Calibri',
        fontWeight: textData.isBold ? FontWeight.bold : FontWeight.normal,
        fontSize: textData.fontSize,
        color: finalColor,
      ),
    );

    final textPainter = TextPainter(
      text: textSpan,
      textDirection: TextDirection.ltr,
    );

    textPainter.layout(
      maxWidth: 800 - textData.x - 16 > 0 ? 800 - textData.x - 16 : 800,
    );
    textPainter.paint(canvas, Offset(textData.x, textData.y));
  }

  void _paintStroke(Canvas canvas, model.Stroke strokeData) {
    if (strokeData.points.isEmpty) return;

    // Use actual pressure data stored per point
    final points = <PointVector>[];
    for (int i = 0; i < strokeData.points.length; i++) {
      points.add(
        PointVector(
          strokeData.points[i].x,
          strokeData.points[i].y,
          i < strokeData.pressure.length ? strokeData.pressure[i] : 1.0,
        ),
      );
    }

    final stroke = getStroke(
      points,
      options: StrokeOptions(
        size: strokeData.strokeWidth,
        thinning: 0.7,
        smoothing: 0.5,
        streamline: 0.5,
        simulatePressure:
            false, // Turn off simulation, rely on actual pressure from stylus
      ),
    );

    final path = Path();
    if (stroke.isEmpty) return;

    path.moveTo(stroke.first.dx, stroke.first.dy);
    for (int i = 1; i < stroke.length - 1; ++i) {
      final p0 = stroke[i];
      final p1 = stroke[i + 1];
      path.quadraticBezierTo(
        p0.dx,
        p0.dy,
        (p0.dx + p1.dx) / 2,
        (p0.dy + p1.dy) / 2,
      );
    }

    Color finalColor = Colors.black;
    if (strokeData.color.startsWith('#')) {
      final hex = strokeData.color.substring(1);
      finalColor = Color(int.parse(hex, radix: 16));
    }

    // Smart Color: if background is AMOLED Black and stroke is Black, render as white
    if (!hasPdf &&
        backgroundColor == Colors.black &&
        finalColor == Colors.black) {
      finalColor = Colors.white;
    }

    final paint = Paint()
      ..color = finalColor
      ..style = PaintingStyle.fill;

    if (strokeData.color == '#00000000') {
      paint.blendMode = BlendMode.clear;
    }

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

// Background Grid Painter
class GridPainter extends CustomPainter {
  final Color gridColor;

  GridPainter({
    this.gridColor = const Color(0x262196F3),
  }); // Default Colors.blue.withOpacity(0.15)

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = gridColor
      ..strokeWidth = 1.0;

    const double gridSize = 30.0;

    // Draw horizontal lines
    for (double i = 0; i < size.height; i += gridSize) {
      canvas.drawLine(Offset(0, i), Offset(size.width, i), paint);
    }

    // Draw vertical lines
    for (double i = 0; i < size.width; i += gridSize) {
      canvas.drawLine(Offset(i, 0), Offset(i, size.height), paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class EraserIconWidget extends StatelessWidget {
  final Color color;
  const EraserIconWidget({super.key, required this.color});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size(24, 24),
      painter: _EraserIconPainter(color),
    );
  }
}

class _EraserIconPainter extends CustomPainter {
  final Color color;
  _EraserIconPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeJoin = StrokeJoin.round;

    canvas.translate(size.width / 2, size.height / 2);
    canvas.rotate(-0.5);
    canvas.drawRect(
      Rect.fromCenter(
        center: Offset.zero,
        width: size.width * 0.7,
        height: size.height * 0.4,
      ),
      paint,
    );
    canvas.drawLine(
      Offset(0, -size.height * 0.2),
      Offset(0, size.height * 0.2),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

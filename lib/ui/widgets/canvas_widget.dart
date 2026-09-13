import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import '../../providers/note_providers.dart';
import '../../providers/settings_provider.dart';
import '../../data/models/note_model.dart' as model;
import 'package:pdfx/pdfx.dart';

class CanvasWidget extends ConsumerStatefulWidget {
  final bool isMinimal;
  const CanvasWidget({super.key, this.isMinimal = false});

  @override
  ConsumerState<CanvasWidget> createState() => _CanvasWidgetState();
}

class _CanvasWidgetState extends ConsumerState<CanvasWidget> {
  model.StrokeData? _currentStroke;
  
  bool _isDrawing = false;
  
  // Toolbar State
  bool _isTextMode = false;
  bool _isTextBold = false;
  String? _activeEditingTextId;
  final TextEditingController _textController = TextEditingController();
  final FocusNode _textFocusNode = FocusNode();
  bool _isEraserMode = false;
  bool _isHighlighterMode = false;
  bool _isBarrelEraserActive = false; // Tracks if barrel button is held
  bool _isSecondBtnHighlighter = false; // Tracks second pen button for highlighter
  
  String _debugPenState = "Waiting for pen..."; // For debugging Lenovo Pen
  
  double _strokeSize = 2.0;
  double _eraserSize = 20.0;
  Color _selectedColor = Colors.black;

  // Highlighter settings
  static const Color _highlighterColor = Color(0x80FFFF00); // Semi-transparent yellow
  static const double _highlighterSize = 18.0;
  
  // Undo/Redo State
  final List<model.StrokeData> _undoHistory = [];

  // Colors available in the toolbar
  final List<Color> _colors = [
    Colors.black,
    Colors.green,
    Colors.red,
  ];

  static const _penChannel = MethodChannel('inkflow/pen_barrel');

  PdfController? _pdfController;
  bool _hasPdf = false;
  int _pdfPageCount = 1;
  
  final TransformationController _transformationController = TransformationController();

  @override
  void initState() {
    super.initState();
    _penChannel.setMethodCallHandler(_handlePenChannel);
  }

  void _initPdfController(String pdfPath) {
    if (_pdfController == null) {
      _hasPdf = true;
      final docFuture = PdfDocument.openFile(pdfPath);
      _pdfController = PdfController(
        document: docFuture,
      );
      docFuture.then((doc) {
        if (mounted) {
          setState(() {
            _pdfPageCount = doc.pagesCount;
          });
        }
      }).catchError((_) {});
    }
  }

  Future<void> _importPdf(model.Note activeNote) async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
    );
    if (file != null && file.path != null) {
      setState(() {
        activeNote.pdfPath = file.path;
        activeNote.lastModified = DateTime.now();
        // Reset old controller
        _pdfController?.dispose();
        _pdfController = null;
        _hasPdf = false;
        _pdfPageCount = 1;
      });
      ref.read(notesProvider.notifier).updateNote(activeNote);
      _initPdfController(file.path!);
    }
  }

  @override
  void dispose() {
    if (_activeEditingTextId != null) {
      final activeNote = ref.read(activeNoteProvider);
      if (activeNote != null) {
        try {
          final currentText = activeNote.texts.firstWhere((t) => t.id == _activeEditingTextId);
          if (_textController.text.trim().isEmpty) {
            activeNote.texts.remove(currentText);
          } else {
            currentText.text = _textController.text;
          }
          activeNote.lastModified = DateTime.now();
          ref.read(notesProvider.notifier).updateNote(activeNote);
        } catch (_) {}
      }
    }
    _textFocusNode.dispose();
    _pdfController?.dispose();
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
      print('=== RAW PEN DEBUG === [msg:$msg] penFlags: 0x${penFlags.toRadixString(16)} | pointerFlags: 0x${ptrFlags.toRadixString(16)} | btnChange: $btnChange');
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

    if (activeNote.pdfPath != null) {
      _initPdfController(activeNote.pdfPath!);
    }

    final settings = ref.watch(settingsProvider);
    final isTouchDrawingEnabled = settings.isTouchDrawingEnabled;
    final canvasBackgroundColor = settings.backgroundColor;

    return Column(
      children: [
        _buildToolbar(activeNote, canvasBackgroundColor),
        const Divider(height: 1),
        // Canvas Area
        Expanded(
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.keyZ, control: true): () => _undo(activeNote),
              const SingleActivator(LogicalKeyboardKey.keyY, control: true): () => _redo(activeNote),
              const SingleActivator(LogicalKeyboardKey.keyZ, control: true, shift: true): () => _redo(activeNote),
              const SingleActivator(LogicalKeyboardKey.keyS, control: true): () {
                ref.read(notesProvider.notifier).updateNote(activeNote);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Saved manually!'), duration: Duration(seconds: 1)),
                );
              },
            },
            child: Focus(
              autofocus: true,
              child: Container(
                color: Theme.of(context).colorScheme.surfaceVariant,
                child: SingleChildScrollView(
                  physics: _isDrawing ? const NeverScrollableScrollPhysics() : const BouncingScrollPhysics(),
                  child: Center(
                    child: Container(
                      width: 800,
                      height: 1131.0 * (_hasPdf ? _pdfPageCount : 1), // Dynamically scale height based on PDF pages
                      color: canvasBackgroundColor,
                      child: ClipRect(
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final actualCanvasWidth = constraints.maxWidth;
                            return InteractiveViewer(
                              clipBehavior: Clip.none,
                              transformationController: _transformationController,
                              minScale: 0.1,
                              maxScale: 20.0,
                              boundaryMargin: const EdgeInsets.all(double.infinity),
                              panEnabled: true, // Allow 1-finger pan for extremely smooth navigation
                              constrained: false,
                              child: SizedBox(
                                width: 800,
                                height: 1131.0 * (_hasPdf ? _pdfPageCount : 1),
                                child: RawGestureDetector(
                                  gestures: {
                                    StylusDrawingGestureRecognizer: GestureRecognizerFactoryWithHandlers<StylusDrawingGestureRecognizer>(
                                      () => StylusDrawingGestureRecognizer(
                                        isTouchDrawingEnabled: ref.read(settingsProvider).isTouchDrawingEnabled,
                                      ),
                                      (instance) {},
                                    ),
                                  },
                                  child: Stack(
                                  children: [
                                    // 0. PDF Background Layer
                                    if (_hasPdf && _pdfController != null)
                                      Positioned.fill(
                                        child: IgnorePointer(
                                          child: PdfView(
                                            controller: _pdfController!,
                                            scrollDirection: Axis.vertical,
                                            physics: const NeverScrollableScrollPhysics(),
                                            pageSnapping: false,
                                          ),
                                        ),
                                      ),
                                    // 1. Background Grid Layer
                                    Positioned.fill(
                                      child: RepaintBoundary(
                                        child: CustomPaint(
                                          painter: GridPainter(
                                            gridColor: canvasBackgroundColor == Colors.black 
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
                                          onPointerDown: (event) {
                                            if (_activeEditingTextId != null) {
                                              // Save current text
                                              try {
                                                final currentText = activeNote.texts.firstWhere((t) => t.id == _activeEditingTextId);
                                                if (_textController.text.trim().isEmpty) {
                                                  activeNote.texts.remove(currentText);
                                                } else {
                                                  currentText.text = _textController.text;
                                                }
                                                setState(() {
                                                  _activeEditingTextId = null;
                                                  activeNote.lastModified = DateTime.now();
                                                });
                                                ref.read(notesProvider.notifier).updateNote(activeNote);
                                              } catch (_) {}
                                            } else if (_isTextMode) {
                                              _createNewText(event.localPosition, activeNote);
                                              return;
                                            }
                                            
                                            if (_isTextMode) return;
                                            print('>>> POINTER DOWN | kind=${event.kind.name} | buttons=${event.buttons} | device=${event.device} | pressure=${event.pressure}');
                                            _onPointerDown(event, activeNote);
                                          },
                                          onPointerMove: (event) {
                                            if (_currentStroke != null && _currentStroke!.points.length == 1) {
                                              print('>>> POINTER MOVE | kind=${event.kind.name} | buttons=${event.buttons} | device=${event.device}');
                                            }
                                            _onPointerMove(event, activeNote);
                                          },
                                          onPointerUp: (event) {
                                            print('>>> POINTER UP   | kind=${event.kind.name} | buttons=${event.buttons} | device=${event.device}');
                                            _onPointerUp(event, activeNote);
                                          },
                                          onPointerCancel: (event) {
                                            print('>>> POINTER CANCEL | kind=${event.kind.name} | buttons=${event.buttons}');
                                            _onPointerUp(event, activeNote);
                                          },
                                          onPointerSignal: (event) {
                                            print('>>> POINTER SIGNAL | type=${event.runtimeType} | kind=${event.kind.name} | buttons=${event.buttons}');
                                          },
                                          child: Container(
                                            color: Colors.transparent,
                                            width: double.infinity,
                                            height: double.infinity,
                                            child: CustomPaint(
                                              painter: StrokePainter(
                                                strokes: activeNote.strokes,
                                                currentStroke: _currentStroke,
                                                backgroundColor: canvasBackgroundColor,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    
                                    // 3. Text Layer
                                    _buildTextOverlays(activeNote, canvasBackgroundColor, actualCanvasWidth),
                                  ],
                                ),
                              ),
                            ),
                          );
                        }
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTextOverlays(model.Note activeNote, Color canvasBackgroundColor, double actualCanvasWidth) {
    return Stack(
      children: activeNote.texts.map((textData) {
        final isEditing = textData.id == _activeEditingTextId;

        return Positioned(
          left: textData.x,
          top: textData.y,
          child: GestureDetector(
            onPanUpdate: isEditing ? null : (details) {
              setState(() {
                textData.x += details.delta.dx;
                textData.y += details.delta.dy;
                activeNote.lastModified = DateTime.now();
              });
              ref.read(notesProvider.notifier).updateNote(activeNote);
            },
            onTap: () {
              if (!isEditing) {
                setState(() {
                  _activeEditingTextId = textData.id;
                  _textController.text = textData.text;
                });
                _focusTextNode();
              }
            },
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: actualCanvasWidth - textData.x - 16 > 0 ? actualCanvasWidth - textData.x - 16 : actualCanvasWidth),
              child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                border: isEditing 
                    ? Border.all(color: Colors.blueAccent, width: 1.5)
                    : Border.all(color: Colors.transparent),
              ),
              child: isEditing
                  ? TextField(
                        controller: _textController,
                        focusNode: _textFocusNode,
                        autofocus: true,
                        maxLines: null,
                        keyboardType: TextInputType.multiline,
                        style: TextStyle(
                          fontFamily: 'Calibri',
                          fontWeight: textData.isBold ? FontWeight.bold : FontWeight.normal,
                          fontSize: textData.fontSize,
                          color: (canvasBackgroundColor == Colors.black && textData.colorValue == Colors.black.value)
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
                            activeNote.lastModified = DateTime.now();
                          });
                          ref.read(notesProvider.notifier).updateNote(activeNote);
                        },
                        onSubmitted: (value) {
                          setState(() {
                            if (value.trim().isEmpty) {
                              activeNote.texts.remove(textData);
                            } else {
                              textData.text = value;
                            }
                            _activeEditingTextId = null;
                            activeNote.lastModified = DateTime.now();
                          });
                          ref.read(notesProvider.notifier).updateNote(activeNote);
                        },
                      )
                  : Text(
                      textData.text,
                      style: TextStyle(
                        fontFamily: 'Calibri',
                        fontWeight: textData.isBold ? FontWeight.bold : FontWeight.normal,
                        fontSize: textData.fontSize,
                        color: (canvasBackgroundColor == Colors.black && textData.colorValue == Colors.black.value)
                            ? Colors.white
                            : Color(textData.colorValue),
                      ),
                    ),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  void _focusTextNode() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _textFocusNode.requestFocus();
    });
  }

  void _createNewText(Offset position, model.Note activeNote) {
    final newText = model.TextData(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      text: "",
      x: position.dx,
      y: position.dy,
      colorValue: _selectedColor.value,
      fontSize: 24.0,
      isBold: _isTextBold,
    );
    setState(() {
      activeNote.texts.add(newText);
      _activeEditingTextId = newText.id;
      _textController.text = "";
    });
    _focusTextNode();
  }



  Widget _buildToolbar(model.Note activeNote, Color canvasBackgroundColor) {
    final theme = Theme.of(context);
    
    return Container(
      color: theme.colorScheme.surface,
      padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 12.0),
      child: Column(
        children: [
          // Tools row
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                
                // Color Picker
                ..._colors.map((color) => GestureDetector(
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
                      border: _selectedColor == color && !_isEraserMode && !_isHighlighterMode
                          ? Border.all(color: theme.colorScheme.primary, width: 3)
                          : Border.all(color: theme.colorScheme.outlineVariant, width: 1),
                    ),
                  ),
                )),
                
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
                                  decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                                ),
                              );
                            }).toList(),
                          ),
                        );
                      }
                    );
                  },
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 6),
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: !_colors.contains(_selectedColor) && !_isEraserMode && !_isHighlighterMode
                          ? Border.all(color: theme.colorScheme.primary, width: 3)
                          : Border.all(color: theme.colorScheme.outlineVariant, width: 1),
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
                      : Colors.yellow.withOpacity(0.5),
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
                    color: _isTextBold || (activeNote.texts.where((t) => t.id == _activeEditingTextId).firstOrNull?.isBold ?? false)
                        ? theme.colorScheme.primary 
                        : theme.colorScheme.onSurfaceVariant,
                    tooltip: 'Kalın Yazı',
                    onPressed: () {
                      setState(() {
                        if (_activeEditingTextId != null) {
                          final text = activeNote.texts.firstWhere((t) => t.id == _activeEditingTextId);
                          text.isBold = !text.isBold;
                          activeNote.lastModified = DateTime.now();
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
                  icon: Icon(Icons.line_weight, color: theme.colorScheme.onSurfaceVariant),
                  tooltip: 'Çizgi Kalınlığı',
                  initialValue: _strokeSize,
                  onSelected: (val) => setState(() => _strokeSize = val),
                  itemBuilder: (context) => [
                    PopupMenuItem(
                      value: 2.0, 
                      child: Center(child: Container(width: 40, height: 2.0, color: theme.colorScheme.onSurfaceVariant)),
                    ),
                    PopupMenuItem(
                      value: 5.0, 
                      child: Center(child: Container(width: 40, height: 5.0, color: theme.colorScheme.onSurfaceVariant)),
                    ),
                    PopupMenuItem(
                      value: 10.0, 
                      child: Center(child: Container(width: 40, height: 10.0, color: theme.colorScheme.onSurfaceVariant)),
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
                      child: Center(child: Icon(Icons.crop_square, size: 10, color: Colors.grey)),
                    ),
                    const PopupMenuItem(
                      value: 20.0, 
                      child: Center(child: Icon(Icons.crop_square, size: 20, color: Colors.grey)),
                    ),
                    const PopupMenuItem(
                      value: 40.0, 
                      child: Center(child: Icon(Icons.crop_square, size: 40, color: Colors.grey)),
                    ),
                  ],
                ),

                const SizedBox(width: 24),

                // PDF Import
                IconButton(
                  icon: const Icon(Icons.picture_as_pdf),
                  color: theme.colorScheme.onSurfaceVariant,
                  tooltip: 'PDF İçe Aktar',
                  onPressed: () async {
                    // Need to import file_picker
                    // The import is missing in this file maybe? We should add it if missing.
                    // Wait, let's just trigger a method or import it at the top.
                    // I will add _importPdf() method below.
                    _importPdf(activeNote);
                  },
                ),

                const SizedBox(width: 8),
                
                // Undo / Redo (Moved to end)
                IconButton(
                  icon: const Icon(Icons.undo),
                  color: theme.colorScheme.onSurfaceVariant,
                  onPressed: activeNote.strokes.isEmpty ? null : () => _undo(activeNote),
                  tooltip: 'Undo',
                ),
                IconButton(
                  icon: const Icon(Icons.redo),
                  color: theme.colorScheme.onSurfaceVariant,
                  onPressed: _undoHistory.isEmpty ? null : () => _redo(activeNote),
                  tooltip: 'Redo',
                ),
                const SizedBox(width: 24),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _undo(model.Note activeNote) {
    if (activeNote.strokes.isNotEmpty) {
      setState(() {
        _undoHistory.add(activeNote.strokes.removeLast());
        activeNote.lastModified = DateTime.now();
      });
      ref.read(notesProvider.notifier).updateNote(activeNote);
    }
  }

  void _redo(model.Note activeNote) {
    if (_undoHistory.isNotEmpty) {
      setState(() {
        activeNote.strokes.add(_undoHistory.removeLast());
        activeNote.lastModified = DateTime.now();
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

  void _onPointerDown(PointerEvent event, model.Note activeNote) {
    if (!_shouldDraw(event)) return;
    
    // Barrel button detection: combine native Windows channel + Dart-side fallback
    final bool dartBarrel = _isBarrelEraserPressed(event);
    final bool effectiveEraser = _isEraserMode || _isBarrelEraserActive || dartBarrel;
    final bool effectiveHighlighter = _isHighlighterMode || _isSecondBtnHighlighter;
                                 
    final offset = event.localPosition;
    final pressure = _normalizePressure(event);
    
    // Determine color and size based on active mode
    final int strokeColor;
    final double strokeSize;
    if (effectiveEraser) {
      strokeColor = _selectedColor.value;
      strokeSize = _eraserSize;
    } else if (effectiveHighlighter) {
      strokeColor = _highlighterColor.value;
      strokeSize = _highlighterSize;
    } else {
      strokeColor = _selectedColor.value;
      strokeSize = _strokeSize;
    }
    
    setState(() {
      _isDrawing = true;
      _debugPenState = "Down: eraser=$effectiveEraser, hl=$effectiveHighlighter";
      
      _currentStroke = model.StrokeData(
        points: [model.OffsetData(offset.dx, offset.dy, pressure, DateTime.now().millisecondsSinceEpoch)],
        colorValue: strokeColor,
        size: strokeSize,
        isEraser: effectiveEraser,
      );
      // Clear redo history when new stroke starts
      _undoHistory.clear();
    });
  }

  void _onPointerMove(PointerEvent event, model.Note activeNote) {
    if (_currentStroke == null) return;
    
    final offset = event.localPosition;
    final pressure = _normalizePressure(event);

    setState(() {
      _debugPenState = "Move: buttons=${event.buttons}, kind=${event.kind.name}";
      _currentStroke!.points.add(model.OffsetData(offset.dx, offset.dy, pressure, DateTime.now().millisecondsSinceEpoch));
    });
  }

  void _onPointerUp(PointerEvent event, model.Note activeNote) {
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
      activeNote.lastModified = DateTime.now();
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
  final List<model.StrokeData> strokes;
  final List<model.TextData>? texts;
  final model.StrokeData? currentStroke;
  final Color backgroundColor;

  StrokePainter({
    required this.strokes, 
    this.texts,
    this.currentStroke,
    this.backgroundColor = Colors.white,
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
    if (backgroundColor == Colors.black && finalColor == Colors.black) {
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
    
    textPainter.layout(maxWidth: 800 - textData.x - 16 > 0 ? 800 - textData.x - 16 : 800);
    textPainter.paint(canvas, Offset(textData.x, textData.y));
  }

  void _paintStroke(Canvas canvas, model.StrokeData strokeData) {
    if (strokeData.points.isEmpty) return;

    // Use actual pressure data stored per point
    final points = strokeData.points.map((p) => Point(p.dx, p.dy, p.pressure)).toList();
    
    final stroke = getStroke(
      points,
      options: StrokeOptions(
        size: strokeData.size,
        thinning: 0.7,
        smoothing: 0.5,
        streamline: 0.5,
        simulatePressure: false, // Turn off simulation, rely on actual pressure from stylus
      ),
    );

    final path = Path();
    if (stroke.isEmpty) return;

    path.moveTo(stroke.first.dx, stroke.first.dy);
    for (int i = 1; i < stroke.length - 1; ++i) {
      final p0 = stroke[i];
      final p1 = stroke[i + 1];
      path.quadraticBezierTo(p0.dx, p0.dy, (p0.dx + p1.dx) / 2, (p0.dy + p1.dy) / 2);
    }

    Color finalColor = Color(strokeData.colorValue);
    
    // Smart Color: if background is AMOLED Black and stroke is Black, render as white
    if (backgroundColor == Colors.black && finalColor == Colors.black) {
      finalColor = Colors.white;
    }

    final paint = Paint()
      ..color = finalColor
      ..style = PaintingStyle.fill;
      
    if (strokeData.isEraser) {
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

  GridPainter({this.gridColor = const Color(0x262196F3)}); // Default Colors.blue.withOpacity(0.15)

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
    canvas.drawRect(Rect.fromCenter(center: Offset.zero, width: size.width * 0.7, height: size.height * 0.4), paint);
    canvas.drawLine(Offset(0, -size.height * 0.2), Offset(0, size.height * 0.2), paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class StylusDrawingGestureRecognizer extends OneSequenceGestureRecognizer {
  final bool isTouchDrawingEnabled;

  StylusDrawingGestureRecognizer({required this.isTouchDrawingEnabled});

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (event.kind == PointerDeviceKind.stylus || event.kind == PointerDeviceKind.invertedStylus) {
      startTrackingPointer(event.pointer, event.transform);
      resolve(GestureDisposition.accepted);
    } else if (isTouchDrawingEnabled && event.kind == PointerDeviceKind.touch) {
      startTrackingPointer(event.pointer, event.transform);
      resolve(GestureDisposition.accepted);
    } else {
      resolve(GestureDisposition.rejected);
    }
  }

  @override
  String get debugDescription => 'stylusDrawing';

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  void handleEvent(PointerEvent event) {}
}

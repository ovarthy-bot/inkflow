import 'dart:io';
import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:flutter/services.dart';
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
  
  // Optimizasyon: Çizim sırasında tüm widget ağacını (özellikle PDF arka planını)
  // yeniden oluşturmamak (rebuild) için sadece çizim katmanını tetikleyecek notifier.
  final ValueNotifier<int> _strokeUpdateNotifier = ValueNotifier(0);

  // Pointer event throttling: Tek elle ve kalem istediğinde işleme girmek
  // bunun yerine sampling ile sıklığını ayarla. 60 FPS'te her 2-3 event işle.
  int _lastProcessedPointerMoveTime = 0;
  static const int _pointerMoveThrottleMs = 8; // ~120 FPS desteği

  // Çizim optimizasyonu: çok yakın noktaları filtrelemek için minimum mesafe
  Offset? _lastRecordedPoint;
  static const double _minPointDistance = 0.5; // 0.5px'ten daha yakın noktaları atla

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

  double _strokeSize = 3.5; // Orta boy kalem — kullanıcı tercihi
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
  PdfDocument? _pdfDocument;
  final Set<int> _loadingPages = {};
  Timer? _scrollDebounceTimer;

  String? _currentImagePath;
  bool _hasImage = false;

  String? _selectedImageId;
  bool _isManipulatingImage = false;
  ImageHitTarget? _imageDragTarget;
  String? _imageDragId;
  Offset? _imageDragLast;
  Offset? _lastPointerPos; // LongPress paste için

  // In-place kırpma modu
  String? _cropImageId;
  Rect? _inPlaceCropRect;
  Alignment? _activeCropHandle; // Sürüklenen köşe tutamacı
  Offset? _cropDragLastCanvas; // Son pointer konumu (canvas koordinat)

  final TransformationController _transformationController =
      TransformationController();
  bool _isZoomInitialized = false;

  @override
  void initState() {
    super.initState();
    _penChannel.setMethodCallHandler(_handlePenChannel);
    _transformationController.addListener(_onScrollChanged);
  }

  void _onScrollChanged() {
    if (!_hasPdf || _pdfDocument == null) return;
    
    // Debounce the load requests to prevent choking UI thread during fast scrolls
    _scrollDebounceTimer?.cancel();
    _scrollDebounceTimer = Timer(const Duration(milliseconds: 100), () {
      if (mounted) _checkAndLoadVisiblePages();
    });
  }

  void _initPdfController(String pdfPath) {
    if (!_hasPdf) {
      _hasPdf = true;
      PdfDocument.openFile(pdfPath).then((doc) {
        if (mounted) {
          setState(() {
            _pdfDocument = doc;
            _pdfPageCount = doc.pagesCount;
            _pdfPages = List.filled(doc.pagesCount, null);
          });
          
          WidgetsBinding.instance.addPostFrameCallback((_) {
            final width = MediaQuery.of(context).size.width;
            final scale = width / 800.0;
            _transformationController.value = Matrix4.identity()..scale(scale);
            _checkAndLoadVisiblePages();
          });
        }
      }).catchError((_) {});
    }
  }

  void _checkAndLoadVisiblePages() {
    if (_pdfDocument == null) return;

    final Matrix4 m = _transformationController.value;
    final double scale = m.entry(0, 0);
    final double ty = m.entry(1, 3);
    final double currentOffset = -ty;

    final double scaledPageHeight = 1131.0 * scale;
    if (scaledPageHeight <= 0) return;

    final int firstVisible = (currentOffset / scaledPageHeight).floor();
    final int lastVisible = ((currentOffset + _viewportHeight) / scaledPageHeight).ceil();

    // Preload +/- 1 page (reduced from 2 for better performance)
    // Visible pages yüksek öncelikle, ötesi daha sonra yüklenir
    final int startPage = math.max(0, firstVisible - 1);
    final int endPage = math.min(_pdfPageCount - 1, lastVisible + 1);

    // Görünür sayfaları önce yükle (firstVisible to lastVisible)
    final List<int> visiblePages = [];
    final List<int> preloadPages = [];

    for (int i = startPage; i <= endPage; i++) {
      if (_pdfPages[i] == null && !_loadingPages.contains(i)) {
        if (i >= firstVisible && i <= lastVisible) {
          visiblePages.add(i); // Visible first
        } else {
          preloadPages.add(i); // Then preload adjacent
        }
      }
    }

    // Görünür sayfaları hemen yükle, ötesini daha sonra
    final pagesToLoadNow = visiblePages;
    final pagesToLoadLater = preloadPages;

    // Bellek yönetimi: daha eski sayfaları unload et
    bool didUnload = false;
    for (int i = 0; i < _pdfPageCount; i++) {
      if ((i < startPage - 2 || i > endPage + 2) && _pdfPages[i] != null) {
        _pdfPages[i] = null; // Unload to save memory
        didUnload = true;
      }
    }

    if (pagesToLoadNow.isNotEmpty) {
      _enqueuePagesToLoad(pagesToLoadNow);
    }

    // Preload later pages with lower priority
    if (pagesToLoadLater.isNotEmpty) {
      Future.delayed(Duration(milliseconds: 200), () {
        if (mounted) {
          _enqueuePagesToLoad(pagesToLoadLater);
        }
      });
    }

    if (didUnload && mounted) {
      setState(() {});
    }
  }

  void _enqueuePagesToLoad(List<int> pages) async {
    for (int i in pages) {
      _loadingPages.add(i);
    }

    // Sayfaları paralel olarak yükle ama maksimum 2 eş zamanlı render
    // (CPU/GPU üzerinde aşırı yük binmemesi için)
    const maxConcurrent = 2;
    for (int i = 0; i < pages.length; i += maxConcurrent) {
      final batch = pages.sublist(
        i,
        math.min(i + maxConcurrent, pages.length),
      );

      await Future.wait(batch.map((pageIdx) async {
        if (!mounted) return;
        if (_pdfPages[pageIdx] != null) {
          _loadingPages.remove(pageIdx);
          return;
        }

        try {
          final page = await _pdfDocument!.getPage(pageIdx + 1);
          // Optimize: JPEG çözünürlüğünü azalt mobile/tablet için
          // Desktop: full resolution, Mobile: %80 of page size
          final scale = MediaQuery.of(context).size.width / 800.0;
          final renderWidth = (page.width * scale).toInt();
          final renderHeight = (page.height * scale).toInt();

          final pageImage = await page.render(
            width: renderWidth,
            height: renderHeight,
            format: PdfPageImageFormat.jpeg,
          );

          if (mounted && pageImage != null) {
            setState(() {
              _pdfPages[pageIdx] = pageImage.bytes;
            });
          }
          await page.close();
        } catch (e) {
          print("Error rendering page $pageIdx: $e");
        }
        _loadingPages.remove(pageIdx);
      }));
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
    _scrollDebounceTimer?.cancel();
    _transformationController.removeListener(_onScrollChanged);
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
      // Varsayılan (center) çapraz eksen hizalaması, Expanded'in çocuğuna
      // GEVŞEK bir genişlik kısıtı verir. İçindeki Stack'in tüm çocukları
      // Positioned olduğundan (doğal boyut belirleyen bir çocuk yok), Stack
      // kendini genişlik=0 olarak boyutlandırır — bu da hem tuvalin
      // görünmemesine hem de dokunuşların hiç ulaşmamasına yol açıyordu.
      // stretch, Expanded'e tam genişlik (sıkı kısıt) vererek bunu düzeltir.
      crossAxisAlignment: CrossAxisAlignment.stretch,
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
                      // Navigator geçiş animasyonu sırasında LayoutBuilder bir
                      // kare için 0 genişlik/yükseklik bildirebilir. Bu karede
                      // devam edilirse minScale=0 hesaplanır ve aşağıdaki
                      // "ilk zoom" bloğu _transformationController'a KALICI
                      // olarak sıfır ölçekli bir matris yazar (_isZoomInitialized
                      // bir daha güncellenmediği için) — tüm tuval o notta bir
                      // daha asla görünmez hale gelir. Bu geçersiz kareyi atla.
                      if (constraints.maxWidth <= 0 ||
                          constraints.maxHeight <= 0) {
                        return const SizedBox.shrink();
                      }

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
                                  _cropImageId == null &&
                                  !_isDrawing &&
                                  !isTouchDrawingEnabled &&
                                  !_isManipulatingImage,
                              scaleEnabled:
                                  _cropImageId == null &&
                                  !_isDrawing &&
                                  !_isManipulatingImage,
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
                                        clipBehavior: Clip.none,
                                        children: [
                                          // 0. PDF Background Layer
                                          // RepaintBoundary: PDF layer'ı çizim layer'ından
                                          // ayrıştırarak çizim sırasında yeniden render edilmesini engelle
                                          if (_hasPdf && _pdfPages.isNotEmpty)
                                            Positioned.fill(
                                              child: RepaintBoundary(
                                                child: IgnorePointer(
                                                  child: Column(
                                                    children: _pdfPages
                                                        .asMap()
                                                        .entries
                                                        .map(
                                                          (entry) => Expanded(
                                                            child: SizedBox(
                                                              width: double.infinity,
                                                              child: entry.value != null
                                                                  ? Image.memory(
                                                                      entry.value!,
                                                                      fit: BoxFit.fill,
                                                                      gaplessPlayback: true,
                                                                      filterQuality: FilterQuality.medium,
                                                                    )
                                                                  : Container(
                                                                      color: Colors.white,
                                                                      child: Center(
                                                                        child: CircularProgressIndicator(
                                                                          color: Colors.grey.withValues(alpha: 0.3),
                                                                          strokeWidth: 2,
                                                                        ),
                                                                      ),
                                                                    ),
                                                            ),
                                                          ),
                                                        )
                                                        .toList(),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          // 0.1 Images Layer
                                          ...activeNote.images.map((img) {
                                            return ImageTransformBox(
                                              imageData: img,
                                              isSelected:
                                                  _selectedImageId == img.id,
                                            );
                                          }),
                                          // 0.15. In-place Crop Overlay
                                          if (_cropImageId != null)
                                            _buildInPlaceCropOverlay(
                                              activeNote,
                                            ),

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
                                              child: GestureDetector(
                                                behavior:
                                                    HitTestBehavior.translucent,
                                                onLongPress: () {
                                                  if (!ImageManipulationHelper
                                                      .hasClipboardImage) {
                                                    return;
                                                  }
                                                  if (_selectedImageId !=
                                                      null) {
                                                    return;
                                                  }
                                                  if (_cropImageId != null) {
                                                    return;
                                                  }
                                                  if (_isDrawing) {
                                                    setState(() {
                                                      _currentStroke = null;
                                                      _isDrawing = false;
                                                    });
                                                  }
                                                  _pasteAtCanvasPos(
                                                    _lastPointerPos ??
                                                        const Offset(100, 100),
                                                    activeNote,
                                                  );
                                                },
                                                child: Listener(
                                                  behavior: HitTestBehavior
                                                      .translucent,
                                                  onPointerDown: (event) {
                                                    _lastPointerPos =
                                                        event.localPosition;
                                                    // Kırpma modunda Listener, köşe sürüklemeyi yönetir
                                                    if (_cropImageId != null) {
                                                      _handleCropPointerDown(
                                                        event,
                                                        activeNote,
                                                      );
                                                      return; // Çizimi her koşulda engelle
                                                    }
                                                    if (_handleImagePointerDown(
                                                      event,
                                                      activeNote,
                                                    )) {
                                                      return;
                                                    }

                                                    if (event.kind ==
                                                        PointerDeviceKind
                                                            .touch) {
                                                      _activeTouchPointers.add(
                                                        event.pointer,
                                                      );
                                                      if (_activeTouchPointers
                                                              .length >=
                                                          2) {
                                                        _multiTouchGesture =
                                                            true;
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
                                                          () =>
                                                              _isStylusActive =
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
                                                    // Fast path: Ignore non-drawing events early
                                                    if (_multiTouchGesture) return;
                                                    if (_cropImageId != null) {
                                                      _handleCropPointerMove(
                                                        event,
                                                        activeNote,
                                                      );
                                                      return;
                                                    }
                                                    if (_handleImagePointerMove(
                                                      event,
                                                      activeNote,
                                                    )) {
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
                                                    if (_cropImageId != null) {
                                                      _handleCropPointerUp(
                                                        event,
                                                      );
                                                      return;
                                                    }
                                                    final consumed =
                                                        _handleImagePointerUp(
                                                          event,
                                                          activeNote,
                                                        );
                                                    if (event.kind ==
                                                        PointerDeviceKind
                                                            .touch) {
                                                      _activeTouchPointers
                                                          .remove(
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
                                                          () =>
                                                              _isStylusActive =
                                                                  false,
                                                        );
                                                      }
                                                    }
                                                    if (consumed ||
                                                        _multiTouchGesture) {
                                                      return;
                                                    }
                                                    _onPointerUp(
                                                      event,
                                                      activeNote,
                                                    );
                                                  },
                                                  onPointerCancel: (event) {
                                                    final consumed =
                                                        _handleImagePointerUp(
                                                          event,
                                                          activeNote,
                                                        );
                                                    if (event.kind ==
                                                        PointerDeviceKind
                                                            .touch) {
                                                      _activeTouchPointers
                                                          .remove(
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
                                                          () =>
                                                              _isStylusActive =
                                                                  false,
                                                        );
                                                      }
                                                    }
                                                    if (consumed ||
                                                        _multiTouchGesture) {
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
                                                    child: ValueListenableBuilder<int>(
                                                      valueListenable: _strokeUpdateNotifier,
                                                      builder: (context, _, __) {
                                                        return CustomPaint(
                                                          painter: StrokePainter(
                                                            strokes: activeNote.strokes,
                                                            currentStroke: _currentStroke,
                                                            backgroundColor: canvasBackgroundColor,
                                                            hasPdf: _hasPdf,
                                                          ),
                                                        );
                                                      },
                                                    ),
                                                  ),
                                                ),
                                              ), // GestureDetector (LongPress paste)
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

                          // In-place Kırpma: Onayla / İptal butonları
                          if (_cropImageId != null)
                            Positioned(
                              bottom: 80,
                              right: 16,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  FloatingActionButton(
                                    heroTag: 'crop_confirm',
                                    backgroundColor: Colors.green,
                                    onPressed: () =>
                                        _confirmInPlaceCrop(activeNote),
                                    child: const Icon(
                                      Icons.check,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  FloatingActionButton.small(
                                    heroTag: 'crop_cancel',
                                    backgroundColor: Colors.red.shade700,
                                    onPressed: _cancelInPlaceCrop,
                                    child: const Icon(
                                      Icons.close,
                                      color: Colors.white,
                                    ),
                                  ),
                                ],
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

                          // Aktif metin düzenleyici: ekran uzayında, InteractiveViewer
                          // transformunun dışında (bkz. _buildActiveTextEditorOverlay).
                          _buildActiveTextEditorOverlay(
                            activeNote,
                            canvasBackgroundColor,
                            _hasPdf,
                          ),

                          // Özel Kaydırma Çubuğu (Custom Scrollbar)
                          AnimatedBuilder(
                            animation: _transformationController,
                            builder: (context, child) {
                              final Matrix4 m = _transformationController.value;
                              final double scale = m.entry(0, 0);
                              final double ty = m.entry(1, 3);
                              final double scaledHeight = canvasHeight * scale;
                              
                              if (scaledHeight <= _viewportHeight) {
                                return const SizedBox.shrink();
                              }
                              
                              final double maxOffset = scaledHeight - _viewportHeight;
                              double currentOffset = -ty;
                              if (currentOffset < 0) currentOffset = 0;
                              if (currentOffset > maxOffset) currentOffset = maxOffset;
                              
                              // Google Drive style fixed height thumb
                              final double thumbHeight = 48.0;
                              final double maxThumbTop = _viewportHeight - thumbHeight;
                              final double scrollRatio = maxOffset == 0 ? 0 : currentOffset / maxOffset;
                              final double thumbTop = scrollRatio * maxThumbTop;
                              
                              int totalPages = _hasPdf ? _pdfPageCount : activeNote.pageCount;
                              if (totalPages < 1) totalPages = 1;
                              double pageHeight = (canvasHeight * scale) / totalPages;
                              int currentPage = ((currentOffset + (_viewportHeight / 3)) / pageHeight).floor() + 1;
                              if (currentPage < 1) currentPage = 1;
                              if (currentPage > totalPages) currentPage = totalPages;
                              
                              return Positioned(
                                right: 0,
                                top: 0,
                                bottom: 0,
                                width: 120, // Badge + thumb için geniş alan
                                child: Stack(
                                  children: [
                                    // Dokunma (Touch) Alanı
                                    Positioned(
                                      right: 0,
                                      top: 0,
                                      bottom: 0,
                                      width: 40,
                                      child: GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onVerticalDragUpdate: (details) {
                                          final double newThumbTop = thumbTop + details.delta.dy;
                                          double newScrollRatio = maxThumbTop > 0 ? newThumbTop / maxThumbTop : 0;
                                          if (newScrollRatio < 0) newScrollRatio = 0;
                                          if (newScrollRatio > 1) newScrollRatio = 1;
                                          
                                          final double newOffset = newScrollRatio * maxOffset;
                                          final Matrix4 newMatrix = _transformationController.value.clone();
                                          newMatrix.setEntry(1, 3, -newOffset);
                                          _transformationController.value = newMatrix;
                                        },
                                        onTapDown: (details) {
                                          double tapY = details.localPosition.dy;
                                          double newThumbTop = tapY - (thumbHeight / 2);
                                          double newScrollRatio = maxThumbTop > 0 ? newThumbTop / maxThumbTop : 0;
                                          if (newScrollRatio < 0) newScrollRatio = 0;
                                          if (newScrollRatio > 1) newScrollRatio = 1;
                                          
                                          final double newOffset = newScrollRatio * maxOffset;
                                          final Matrix4 newMatrix = _transformationController.value.clone();
                                          newMatrix.setEntry(1, 3, -newOffset);
                                          _transformationController.value = newMatrix;
                                        },
                                      ),
                                    ),
                                    // Görsel Thumb & Badge (Drive stili)
                                    Positioned(
                                      right: 0,
                                      top: thumbTop,
                                      child: IgnorePointer(
                                        child: Row(
                                          mainAxisAlignment: MainAxisAlignment.end,
                                          crossAxisAlignment: CrossAxisAlignment.center,
                                          children: [
                                            // Sayfa Badge
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFF303030).withValues(alpha: 0.9),
                                                borderRadius: BorderRadius.circular(16),
                                              ),
                                              child: Text(
                                                '$currentPage / $totalPages',
                                                style: const TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w600,
                                                  letterSpacing: 0.5,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            // Thumb (Yarım hap şeklinde)
                                            Container(
                                              width: 32,
                                              height: thumbHeight,
                                              decoration: BoxDecoration(
                                                color: const Color(0xFF303030).withValues(alpha: 0.9),
                                                borderRadius: const BorderRadius.only(
                                                  topLeft: Radius.circular(24),
                                                  bottomLeft: Radius.circular(24),
                                                ),
                                              ),
                                              child: const Center(
                                                child: Icon(
                                                  Icons.unfold_more,
                                                  color: Colors.white,
                                                  size: 20,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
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
                      // Düzenleme sırasında gerçek TextField, InteractiveViewer'ın
                      // transform edilen alt ağacının DIŞINDA, ekran koordinatlarında
                      // _buildActiveTextEditorOverlay tarafından çizilir (bkz. o metod).
                      // Burada sadece boşluk bırakmamak için gizli tutuyoruz.
                      ? const SizedBox.shrink()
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

  /// Aktif düzenlenen metin kutusu için TextField'ı, InteractiveViewer'ın
  /// zoom/pan transformunun DIŞINDA, ekran koordinatlarında çizer.
  ///
  /// Neden: TextField, InteractiveViewer'ın transform edilen alt ağacında
  /// yaşarsa, Flutter'ın kes/kopyala/yapıştır araç çubuğu ve seçim
  /// tutamaçlarının konum/boyut hesaplaması (RenderEditable.getTransformTo)
  /// ambient ölçekle çakışıyor — Android'de küçük/bozuk görünen ve
  /// tıklamaların isabet etmediği araç çubuğunun kök nedeni budur.
  /// Metni ekran uzayına taşımak bu hesaplamayı normale döndürür.
  Widget _buildActiveTextEditorOverlay(
    model.InknoteModel activeNote,
    Color canvasBackgroundColor,
    bool hasPdf,
  ) {
    if (_activeEditingTextId == null) return const SizedBox.shrink();

    final matches = activeNote.texts.where((t) => t.id == _activeEditingTextId);
    if (matches.isEmpty) return const SizedBox.shrink();
    final textData = matches.first;

    return AnimatedBuilder(
      animation: _transformationController,
      builder: (context, _) {
        final Matrix4 m = _transformationController.value;
        final double scale = m.entry(0, 0);
        final Offset screenPos = MatrixUtils.transformPoint(
          m,
          Offset(textData.x, textData.y),
        );

        return Positioned(
          left: screenPos.dx,
          top: screenPos.dy,
          child: Transform.scale(
            scale: scale,
            alignment: Alignment.topLeft,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: 60,
                maxWidth: 800.0 - textData.x - 16 > 0
                    ? 800.0 - textData.x - 16
                    : 800.0,
              ),
              child: TapRegion(
                onTapOutside: (_) {
                  // Seçim araç çubuğu (Kes/Kopyala/Yapıştır) ayrı bir Overlay
                  // katmanında render edilir ve bu TapRegion'ın "dışında"
                  // sayılır. Odak hâlâ TextField'daysa (toolbar butonu focus
                  // çalmaz) bu bir gerçek "dışarı tıklama" değildir — kapatma.
                  if (!_textFocusNode.hasFocus) return;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted || _textFocusNode.hasFocus) return;
                    _commitActiveTextEdit(activeNote);
                  });
                },
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: canvasBackgroundColor.withValues(alpha: 0.001),
                    border: Border.all(
                      color: Theme.of(
                        context,
                      ).colorScheme.primary.withValues(alpha: 0.5),
                      width: 1,
                    ),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: TextField(
                    controller: _textController,
                    focusNode: _textFocusNode,
                    autofocus: true,
                    maxLines: null,
                    keyboardType: TextInputType.multiline,
                    contextMenuBuilder: (context, editableTextState) {
                      // Varsayılan araç çubuğu, elle tutulur tuvalde okunması
                      // zor kalıyor; metin ölçeğini büyüterek Kes/Kopyala/
                      // Yapıştır butonlarını daha kullanıcı dostu boyuta getir.
                      return Theme(
                        data: Theme.of(context).copyWith(
                          textButtonTheme: TextButtonThemeData(
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 24.0,
                                vertical: 16.0,
                              ),
                              minimumSize: const Size(64, 64),
                              tapTargetSize: MaterialTapTargetSize.padded,
                            ),
                          ),
                        ),
                        child: MediaQuery(
                          data: MediaQuery.of(context).copyWith(
                            textScaler: const TextScaler.linear(1.8),
                          ),
                          child: AdaptiveTextSelectionToolbar.editableText(
                            editableTextState: editableTextState,
                          ),
                        ),
                      );
                    },
                    style: TextStyle(
                      fontFamily: 'Calibri',
                      fontWeight: textData.isBold
                          ? FontWeight.bold
                          : FontWeight.normal,
                      fontSize: _getVisualFontSize(textData.fontSize),
                      color:
                          (!hasPdf &&
                              canvasBackgroundColor == Colors.black &&
                              textData.colorValue == Colors.black.toARGB32())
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
                      ref.read(notesProvider.notifier).updateNote(activeNote);
                    },
                    onSubmitted: (_) => _commitActiveTextEdit(activeNote),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _commitActiveTextEdit(model.InknoteModel activeNote) {
    if (_activeEditingTextId == null) return;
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
      ref.read(notesProvider.notifier).updateNote(activeNote);
    } catch (_) {}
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
      child: Scrollbar(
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
              onPressed: () {
                if (_isTextMode) {
                  _commitActiveTextEdit(activeNote);
                  _textFocusNode.unfocus();
                }
                setState(() {
                  _isTextMode = !_isTextMode;
                  _isEraserMode = false;
                  _isHighlighterMode = false;
                });
              },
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

            // Pano'dan Yapıştır (pano doluyken görünür)
            if (ImageManipulationHelper.hasClipboardImage) ...[
              const SizedBox(width: 8),
              IconButton(
                icon: const Icon(Icons.content_paste_rounded),
                color: Theme.of(context).colorScheme.primary,
                tooltip: 'Görseli Yapıştır',
                onPressed: () {
                  // Ekranın üst-ortasına (canvas koordinatları) yapıştır
                  final m = _transformationController.value;
                  final scale = m.entry(0, 0);
                  final tx = m.entry(0, 3);
                  final ty = m.entry(1, 3);
                  final cx =
                      (-tx + MediaQuery.sizeOf(context).width / 2) / scale;
                  final cy = (-ty + _viewportHeight / 2) / scale;
                  _pasteAtCanvasPos(Offset(cx, cy), activeNote);
                },
              ),
            ],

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

  bool _isFingerLikePointer(PointerDeviceKind kind) {
    return kind == PointerDeviceKind.touch || kind == PointerDeviceKind.mouse;
  }

  bool _handleImagePointerDown(
    PointerEvent event,
    model.InknoteModel activeNote,
  ) {
    // Kırpma modu aktifken görsel sürükleme/seçimi engelle;
    // Dokunma olayları crop handle GestureDetector'larına geçsin.
    if (_cropImageId != null) return false;
    if (!_isFingerLikePointer(event.kind)) return false;
    if (activeNote.images.isEmpty) return false;

    final showPaste = ImageManipulationHelper.hasClipboardImage;
    final pos = event.localPosition;

    model.ImageData? hitImg;
    var hitTarget = ImageHitTarget.none;

    if (_selectedImageId != null) {
      final selected = activeNote.images
          .where((i) => i.id == _selectedImageId)
          .firstOrNull;
      if (selected != null) {
        hitTarget = ImageTransformHit.hitTest(
          selected,
          pos,
          selected: true,
          showPaste: showPaste,
        );
        if (hitTarget != ImageHitTarget.none) {
          hitImg = selected;
        }
      }
    }

    if (hitImg == null) {
      for (final img in activeNote.images.reversed) {
        final t = ImageTransformHit.hitTest(
          img,
          pos,
          selected: img.id == _selectedImageId,
          showPaste: showPaste,
        );
        if (t != ImageHitTarget.none) {
          hitImg = img;
          hitTarget = t;
          break;
        }
      }
    }

    if (hitImg == null) {
      if (_selectedImageId != null) {
        setState(() {
          _selectedImageId = null;
          _isManipulatingImage = false;
          _imageDragTarget = null;
          _imageDragId = null;
        });
        widget.onImageSelected?.call(null);
      }
      return false;
    }

    _isManipulatingImage = true;
    _selectedImageId = hitImg.id;
    setState(() {});
    widget.onImageSelected?.call(hitImg);

    if (ImageTransformHit.isMenu(hitTarget)) {
      _runImageMenuAction(
        ImageTransformHit.menuAction(hitTarget)!,
        hitImg,
        activeNote,
      );
      return true;
    }

    _imageDragTarget = hitTarget == ImageHitTarget.none
        ? ImageHitTarget.body
        : hitTarget;
    _imageDragId = hitImg.id;
    _imageDragLast = pos;
    return true;
  }

  bool _handleImagePointerMove(
    PointerEvent event,
    model.InknoteModel activeNote,
  ) {
    if (_imageDragTarget == null ||
        _imageDragId == null ||
        _imageDragLast == null) {
      return false;
    }
    if (!_isFingerLikePointer(event.kind)) return false;

    final img = activeNote.images
        .where((i) => i.id == _imageDragId)
        .firstOrNull;
    if (img == null) return true;

    ImageTransformHit.applyDrag(
      img,
      _imageDragTarget!,
      _imageDragLast!,
      event.localPosition,
    );
    _imageDragLast = event.localPosition;
    setState(() {});
    return true;
  }

  bool _handleImagePointerUp(
    PointerEvent event,
    model.InknoteModel activeNote,
  ) {
    if (_imageDragTarget == null) return false;
    _imageDragTarget = null;
    _imageDragId = null;
    _imageDragLast = null;
    ref.read(notesProvider.notifier).updateNote(activeNote);
    return true;
  }

  void _runImageMenuAction(
    String action,
    model.ImageData image,
    model.InknoteModel activeNote,
  ) {
    switch (action) {
      case 'copy':
        ImageManipulationHelper.copyImage(image);
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('Görsel kopyalandı')));
        }
        widget.onImageAction?.call(action, image);
        setState(() {});
        break;
      case 'cut':
        ImageManipulationHelper.copyImage(image);
        _removeImage(image, activeNote);
        widget.onImageAction?.call(action, image);
        break;
      case 'paste':
        final pasted = ImageManipulationHelper.pasteImage(
          Offset(image.x + 24, image.y + 24),
        );
        if (pasted != null) {
          setState(() {
            activeNote.images.add(pasted);
            _selectedImageId = pasted.id;
            _isManipulatingImage = true;
          });
          ref.read(notesProvider.notifier).updateNote(activeNote);
          widget.onImageSelected?.call(pasted);
        }
        widget.onImageAction?.call(action, image);
        break;
      case 'delete':
        _removeImage(image, activeNote);
        widget.onImageAction?.call(action, image);
        break;
      case 'crop':
        // Dialog açmak yerine doğrudan tuval üzerinde kırpma moduna geç
        setState(() {
          _cropImageId = image.id;
          _inPlaceCropRect = Rect.fromLTWH(0, 0, image.width, image.height);
          _selectedImageId =
              null; // Seçim halkalarını gizle, crop overlay göster
          _isManipulatingImage = false;
        });
        // onImageAction ÇAĞRILMAZ; canvas_screen'de crop handler yok artık
        break;
    }
  }

  // ------------------------------------------------------------------
  // In-place kırpma
  // ── Listener tabanlı kırpma köşesi etkileşimi ─────────────────────────────
  //
  // Bu metodlar GestureDetector yerine raw Listener olaylarını kullanır.
  // Böylece üst katmandaki Drawing Layer veya InteractiveViewer ile
  // hiçbir gesture çakışması yaşanmaz.
  //
  // Koordinat sistemi: event.localPosition = canvas koordinatı (0-800 arası)
  // Resim-yerel koordinat: img.x/y ve rotasyon dönüşümüyle hesaplanır.

  static const List<Alignment> _kCropHandles = [
    Alignment.topLeft,
    Alignment.topCenter,
    Alignment.topRight,
    Alignment.centerLeft,
    Alignment.centerRight,
    Alignment.bottomLeft,
    Alignment.bottomCenter,
    Alignment.bottomRight,
  ];

  /// Kırpma köşesi isabet testi. Canvas koordinatı → resim-yerel koordinat.
  /// Döndürülen Alignment: hangi köşeye dokunuldu (null = hiçbiri).
  Alignment? _cropHitTest(model.ImageData img, Offset canvasPos) {
    if (_inPlaceCropRect == null) return null;
    final local = ImageTransformHit.toLocal(img, canvasPos);
    const hitRadius = 50.0; // Geniş dokunma hedefi (parmak için ~10mm)

    Alignment? nearest;
    double nearestDist = hitRadius;

    for (final align in _kCropHandles) {
      final cx =
          _inPlaceCropRect!.left + (align.x + 1) / 2 * _inPlaceCropRect!.width;
      final cy =
          _inPlaceCropRect!.top + (align.y + 1) / 2 * _inPlaceCropRect!.height;
      final d = (local - Offset(cx, cy)).distance;
      if (d < nearestDist) {
        nearestDist = d;
        nearest = align;
      }
    }
    return nearest;
  }

  /// Pointer aşağı: hangi köşeye basıldığını belirle, sürüklemeye hazırla.
  void _handleCropPointerDown(
    PointerEvent event,
    model.InknoteModel activeNote,
  ) {
    if (_cropImageId == null || _inPlaceCropRect == null) return;
    final img = activeNote.images
        .where((i) => i.id == _cropImageId)
        .firstOrNull;
    if (img == null) return;

    final hit = _cropHitTest(img, event.localPosition);
    if (hit != null) {
      // setState gerekmez; onPointerMove'da gerçek güncelleme olacak
      _activeCropHandle = hit;
      _cropDragLastCanvas = event.localPosition;
    }
    // Handle bulunamasada return void: çizimi zaten engelliyoruz (caller'da return)
  }

  /// Pointer hareketi: aktif köşeyi sürükle, crop rect'i güncelle.
  void _handleCropPointerMove(
    PointerEvent event,
    model.InknoteModel activeNote,
  ) {
    if (_activeCropHandle == null || _cropDragLastCanvas == null) return;
    if (_cropImageId == null || _inPlaceCropRect == null) return;

    final img = activeNote.images
        .where((i) => i.id == _cropImageId)
        .firstOrNull;
    if (img == null) return;

    final prev = _cropDragLastCanvas!;
    final curr = event.localPosition;
    final dx = curr.dx - prev.dx;
    final dy = curr.dy - prev.dy;

    // Canvas delta'yı resim-yerel delta'ya çevir (ters rotasyon uygula)
    final c = math.cos(-img.rotation);
    final sn = math.sin(-img.rotation);
    final localDx = dx * c - dy * sn;
    final localDy = dx * sn + dy * c;

    _cropDragLastCanvas = curr;

    final align = _activeCropHandle!;
    var l = _inPlaceCropRect!.left;
    var t = _inPlaceCropRect!.top;
    var r = _inPlaceCropRect!.right;
    var b = _inPlaceCropRect!.bottom;

    // Sadece ilgili kenarı taşı
    if (align.x < 0) l += localDx;
    if (align.x > 0) r += localDx;
    if (align.y < 0) t += localDy;
    if (align.y > 0) b += localDy;

    // Sınır koruması
    const minCrop = 40.0;
    l = l.clamp(0.0, img.width - minCrop);
    t = t.clamp(0.0, img.height - minCrop);
    r = r.clamp(l + minCrop, img.width.toDouble());
    b = b.clamp(t + minCrop, img.height.toDouble());

    // Anlık güncelleme → setState ile gerçek zamanlı render
    setState(() {
      _inPlaceCropRect = Rect.fromLTRB(l, t, r, b);
    });
  }

  /// Pointer yukarı: sürüklemeyi bitir.
  void _handleCropPointerUp(PointerEvent event) {
    if (_activeCropHandle != null || _cropDragLastCanvas != null) {
      _activeCropHandle = null;
      _cropDragLastCanvas = null;
      // setState gerekmez; görsel zaten doğru durumda
    }
  }

  // ------------------------------------------------------------------

  Widget _buildInPlaceCropOverlay(model.InknoteModel activeNote) {
    final img = activeNote.images
        .where((i) => i.id == _cropImageId)
        .firstOrNull;
    if (img == null || _inPlaceCropRect == null) return const SizedBox.shrink();

    return Positioned(
      left: img.x,
      top: img.y,
      // IgnorePointer: overlay sadece görsel. Tüm etkileşim Listener üzerinden.
      // GestureDetector çakışmasını tamamen önler.
      child: IgnorePointer(
        child: Transform.rotate(
          angle: img.rotation,
          alignment: Alignment.center,
          child: InPlaceCropOverlay(
            imageSize: Size(img.width, img.height),
            cropRect: _inPlaceCropRect!,
            onCropChanged: (_) {}, // no-op: parent Listener üzerinden günceller
          ),
        ),
      ),
    );
  }

  Future<void> _confirmInPlaceCrop(model.InknoteModel activeNote) async {
    final img = activeNote.images
        .where((i) => i.id == _cropImageId)
        .firstOrNull;
    if (img == null || _inPlaceCropRect == null) {
      _cancelInPlaceCrop();
      return;
    }

    final cropRect = _inPlaceCropRect!;
    setState(() {
      _cropImageId = null;
      _inPlaceCropRect = null;
      _activeCropHandle = null;
      _cropDragLastCanvas = null;
    });

    try {
      final newPath = await ImageManipulationHelper.cropImageFile(
        img.path,
        cropRect,
        Size(img.width, img.height),
      );
      // Kırpma sonrası resmin tuval konumunu güncelle (sol/üst kenardan kırpıldıysa kayma)
      img.x +=
          cropRect.left * math.cos(img.rotation) -
          cropRect.top * math.sin(img.rotation);
      img.y +=
          cropRect.left * math.sin(img.rotation) +
          cropRect.top * math.cos(img.rotation);
      img.path = newPath;
      img.width = cropRect.width;
      img.height = cropRect.height;
      setState(() {});
      ref.read(notesProvider.notifier).updateNote(activeNote);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Kırpma hatası: $e')));
      }
    }
  }

  void _cancelInPlaceCrop() {
    setState(() {
      _cropImageId = null;
      _inPlaceCropRect = null;
      _activeCropHandle = null;
      _cropDragLastCanvas = null;
    });
  }

  /// Verilen canvas koordinatına clipboard'daki görseli yapıştırır.
  void _pasteAtCanvasPos(Offset canvasPos, model.InknoteModel activeNote) {
    final pasted = ImageManipulationHelper.pasteImage(canvasPos);
    if (pasted == null) return;
    setState(() {
      activeNote.images.add(pasted);
      _selectedImageId = pasted.id;
      _isManipulatingImage = true;
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
    widget.onImageSelected?.call(pasted);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Görsel yapıştırıldı'),
          duration: Duration(seconds: 1),
        ),
      );
    }
  }

  /// Toolbar paste butonu için: clipboard'dan yapıştır (yukarı sağ bölgeye)
  void _pasteFromClipboard(model.InknoteModel activeNote) {
    final m = _transformationController.value;
    final scale = m.entry(0, 0).clamp(0.1, 20.0);
    final tx = m.entry(0, 3);
    final ty = m.entry(1, 3);
    final cx = (-tx + 200) / scale; // Soldan biraz içeride
    final cy = (-ty + 200) / scale; // Üstten biraz içeride
    _pasteAtCanvasPos(Offset(cx, cy), activeNote);
  }

  void _removeImage(model.ImageData image, model.InknoteModel activeNote) {
    setState(() {
      activeNote.images.removeWhere((i) => i.id == image.id);
      if (_selectedImageId == image.id) {
        _selectedImageId = null;
        _isManipulatingImage = false;
      }
    });
    ref.read(notesProvider.notifier).updateNote(activeNote);
    widget.onImageSelected?.call(null);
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
    final clampedX = offset.dx;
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
      _lastRecordedPoint = Offset(clampedX, clampedY); // Noktaları filtrelemek için sıfırla
      // Clear redo history when new stroke starts
      _undoHistory.clear();
    });
  }

  void _onPointerMove(PointerEvent event, model.InknoteModel activeNote) {
    if (_multiTouchGesture) return;
    if (_currentStroke == null) return;

    // Pointer event throttling: 8ms başına bir kez işle (120 FPS desteği)
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastProcessedPointerMoveTime < _pointerMoveThrottleMs) {
      return; // Çok erken event, atla
    }
    _lastProcessedPointerMoveTime = now;

    final RenderBox? renderBox =
        _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null) return;
    final offset = renderBox.globalToLocal(event.position);
    final pressure = _normalizePressure(event);
    final clampedX = offset.dx;
    final clampedY = offset.dy;

    // PDF arka planını yeniden render etmemek için:
    // _currentStroke verisini güncelle ama setState ÇAĞIRMA.
    // Sadece çizim katmanını tetikleyen ValueNotifier'ı güncelle.

    // Punto filtreleme: çok yakın noktaları atla (Catmull-Rom smoothing zaten yapılıyor)
    final currentPoint = Offset(clampedX, clampedY);
    if (_lastRecordedPoint != null) {
      final distance = (currentPoint - _lastRecordedPoint!).distance;
      if (distance < _minPointDistance) {
        return; // Çok yakın nokta, atla
      }
    }

    _lastRecordedPoint = currentPoint;
    _currentStroke!.points.add(model.Point(clampedX, clampedY));
    _currentStroke!.pressure.add(pressure);
    _strokeUpdateNotifier.value++; // Sadece çizim layer'ını tetikle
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

  /// Küçük resim (thumbnail) modunda metnin görünür boyutu için çarpan.
  /// Canvas: 1.0 (model değeri kullanılır). Thumbnail: 3.0 (canvas ile eşleşir).
  final double textScale;

  // Önceki durum: smart repaint için stroke sayısı ve currentStroke referansını sakla
  int _lastStrokeCount = 0;
  model.Stroke? _lastCurrentStroke;
  List<model.TextData>? _lastTexts;

  StrokePainter({
    required this.strokes,
    this.texts,
    this.currentStroke,
    this.backgroundColor = Colors.white,
    this.hasPdf = false,
    this.textScale = 1.0,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // Sadece silgi varsa saveLayer kullan (masraflı bir operasyon)
    final hasEraser = strokes.any((s) => s.color == '#00000000') ||
        (currentStroke != null && currentStroke!.color == '#00000000');

    if (hasEraser) {
      canvas.saveLayer(Rect.fromLTWH(0, 0, size.width, size.height), Paint());
    }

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

    if (hasEraser) {
      canvas.restore();
    }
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
        // textScale=1.0 → canvas render (model boyutu).
        // textScale=3.0 → thumbnail render (canvas ile eşdeğer görsel boyut).
        fontSize: textData.fontSize * textScale,
        color: finalColor,
      ),
    );

    final textPainter = TextPainter(
      text: textSpan,
      textDirection: TextDirection.ltr,
    );

    // maxWidth: tuvale bağlı — thumbnail'de 280, canvas'ta 800
    // _paintText size parametresini almıyor; sabit 800 yerine yeterince büyük değer
    // (metni gereksiz yerde sarmadan sarar). FittedBox zaten sınırın dışını kırpar.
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

    // Optimize stroke smoothing for performance:
    // - thinning: 0.7 → point pressure variation for realistic pens
    // - smoothing: 0.6 → better curve quality with fewer points
    // - streamline: 0.65 → aggressive point reduction without losing quality
    final stroke = getStroke(
      points,
      options: StrokeOptions(
        size: strokeData.strokeWidth,
        thinning: 0.7,
        smoothing: 0.6, // Slightly increased for smoother curves
        streamline: 0.65, // More aggressive streamline for fewer points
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
  bool shouldRepaint(covariant StrokePainter oldDelegate) {
    // Stroke sayısı değişti mi?
    if (strokes.length != oldDelegate.strokes.length) return true;

    // Çizim halı gelişti mi (yeni noktalar eklendi)?
    // currentStroke referansı değişmişse veya içeriği değişmişse repaint et.
    if (currentStroke != oldDelegate.currentStroke) return true;
    if (currentStroke != null &&
        oldDelegate.currentStroke != null &&
        currentStroke!.points.length != oldDelegate.currentStroke!.points.length) {
      return true;
    }

    // Metin eklenmiş/silinmiş/değişmiş mi?
    if (texts?.length != oldDelegate.texts?.length) return true;

    // Arka plan rengi değişti mi?
    if (backgroundColor != oldDelegate.backgroundColor) return true;

    // PDF durumu değişti mi?
    if (hasPdf != oldDelegate.hasPdf) return true;

    // Hiçbir şey değişmedi → repaint'e gerek yok
    return false;
  }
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

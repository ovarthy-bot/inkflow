import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/note_providers.dart';
import '../../providers/tag_provider.dart';
import '../../data/models/inknote_model.dart' as model;
import '../../data/models/note_filter.dart';
import '../../data/models/note_tag.dart';
import '../widgets/canvas_widget.dart';
import '../widgets/note_filter_sheet.dart';
import 'canvas_screen.dart';
import 'settings_screen.dart';
import '../../utils/pdf_exporter.dart';
import '../../utils/file_storage_helper.dart';
import '../../utils/text_selection_toolbar_helper.dart';
import 'package:file_picker/file_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:pdfx/pdfx.dart' as pdfx;
import '../../services/pdf_text_index_service.dart';
import '../../services/pdf_ocr/drive_ocr_cache_repository.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  final Set<String> _selectedNotes = {};
  NoteFilter _filter = const NoteFilter();

  @override
  void initState() {
    super.initState();
    _checkPermissions();
    // PdfTextIndexService bir singleton olduğundan (Riverpod tarafından
    // yönetilmiyor), OCR/metin önbelleğinin Drive'la senkron çalışabilmesi
    // için not senkronizasyonuyla aynı DriveSyncService örneği burada bir
    // kez enjekte edilir. HomeScreen her zaman uygulamanın kök ekranı
    // olduğundan (bkz. main.dart `home: const HomeScreen()`), bu, herhangi
    // bir PDF açılmadan önce garanti şekilde çalışır.
    PdfTextIndexService.instance.configureDriveCache(
      DriveOcrCacheRepository(ref.read(driveSyncServiceProvider)),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(syncStateProvider.notifier).sync(silent: true);
    });
  }

  Future<void> _checkPermissions() async {
    // Request commonly needed permissions on startup
    await [
      Permission.notification,
      Permission.storage,
      Permission.photos,
      Permission.microphone,
    ].request();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// Not/ayarlar ekranına geçerken arama kutusunun klavye odağını bırakır,
  /// dönüşte ise arama metnini temizler. Aksi hâlde Flutter'ın Navigator'ı,
  /// bir alt rotaya geçerken odaklı kalan TextField'ı geri dönüldüğünde
  /// otomatik olarak yeniden odaklıyor (klavye tekrar açılıyor) ve eski arama
  /// sorgusu listede uygulanmaya devam ediyordu (bkz. kullanıcı raporu:
  /// "liste ekranına dönüldüğünde arama çubuğuna focus olmasın ve arama
  /// çubuğundaki veri silinsin").
  Future<void> _openScreen(Widget screen) async {
    FocusScope.of(context).unfocus();
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => screen),
    );
    if (!mounted) return;
    FocusScope.of(context).unfocus();
    if (_searchQuery.isNotEmpty || _searchController.text.isNotEmpty) {
      _searchController.clear();
      setState(() {
        _searchQuery = '';
      });
    }
  }

  /// PDF içe aktarımı tetiklenir tetiklenmez sorulan onay: kullanıcı OCR
  /// taramasını atlayabilir, dosya yine de standart şekilde içe aktarılır.
  Future<bool> _confirmOcrScan() async {
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('OCR Taraması yapılsın mı?'),
          content: const Text(
            'Evet seçilirse PDF içindeki metinler taranıp aranabilir hale getirilir. '
            'Bu işlem sayfa sayısına göre zaman alabilir.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Hayır'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Evet'),
            ),
          ],
        );
      },
    );
    return result ?? false;
  }

  Future<void> _openFilterSheet() async {
    final result = await showNoteFilterSheet(context, _filter);
    if (result != null && mounted) setState(() => _filter = result);
  }

  /// Seçili notlar için tek bir "Paylaş" menüsü: PDF veya not (metin) olarak.
  Future<void> _showShareSheet(List<model.InknoteModel> notes) async {
    if (notes.isEmpty) return;

    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    notes.length == 1
                        ? 'Paylaş'
                        : '${notes.length} notu paylaş',
                    style: Theme.of(sheetContext).textTheme.titleMedium,
                  ),
                ),
              ),
              ListTile(
                leading: const Icon(
                  Icons.picture_as_pdf_outlined,
                  color: Colors.redAccent,
                ),
                title: const Text('PDF olarak paylaş'),
                onTap: () => Navigator.pop(sheetContext, 'pdf'),
              ),
              ListTile(
                leading: const Icon(Icons.text_snippet_outlined),
                title: const Text('Not olarak paylaş'),
                subtitle: const Text('Metin olarak'),
                onTap: () => Navigator.pop(sheetContext, 'text'),
              ),
              ListTile(
                leading: const Icon(Icons.image_outlined, color: Colors.blueAccent),
                title: const Text('Resim olarak paylaş'),
                onTap: () => Navigator.pop(sheetContext, 'image'),
              ),
            ],
          ),
        );
      },
    );

    if (choice == null || !mounted) return;

    for (final note in notes) {
      if (!mounted) break;
      if (choice == 'pdf') {
        await InknoteModelPdfExporter.showExportDialog(context, note);
      } else if (choice == 'text') {
        await InknoteModelPdfExporter.exportNoteToText(note);
      } else if (choice == 'image') {
        await InknoteModelPdfExporter.exportNoteToImage(context, note);
      }
    }
    if (mounted) setState(() => _selectedNotes.clear());
  }

  @override
  Widget build(BuildContext context) {
    // Sync UI dinleyicisi
    ref.listen(syncStateProvider, (previous, next) {
      if (next.state == SyncState.success) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(next.message ?? 'Başarılı')));
      } else if (next.state == SyncState.error) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(next.message ?? 'Hata'),
            backgroundColor: Colors.red,
          ),
        );
      }
    });

    final syncState = ref.watch(syncStateProvider);
    final driveSync = ref.read(driveSyncServiceProvider);

    Widget syncIcon;
    if (syncState.state == SyncState.syncing) {
      syncIcon = Container(
        width: 24,
        height: 24,
        padding: const EdgeInsets.all(4.0),
        child: const CircularProgressIndicator(
          strokeWidth: 2.0,
          color: Colors.white,
        ),
      );
    } else {
      syncIcon = Icon(
        driveSync.isSignedIn ? Icons.cloud_done : Icons.cloud_off,
      );
    }

    // Tüm notları al ve tarihe göre yeniden eskiye sırala
    final allNotes = ref.watch(notesProvider).toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

    final tagById = {for (final tag in ref.watch(tagsProvider)) tag.id: tag};
    final filter = _filter.retainingTags(tagById.keys.toSet());
    final now = DateTime.now();

    // Etiket / tarih / Quick Memo filtresi, ardından arama filtresi:
    // Başlıkta veya içerikte (metinler veya OCR content) arama yap
    final filteredNotes = allNotes.where((note) {
      if (!filter.matches(note, now)) return false;
      if (_searchQuery.isEmpty) return true;

      final query = _searchQuery.toLowerCase();
      final titleMatch = note.title.toLowerCase().contains(query);
      final textMatch = note.texts.any(
        (t) => t.text.toLowerCase().contains(query),
      );
      final contentMatch = note.content.toLowerCase().contains(query);

      return titleMatch || textMatch || contentMatch;
    }).toList();

    return Scaffold(
      appBar: _selectedNotes.isNotEmpty
          ? AppBar(
              title: Text('${_selectedNotes.length} Seçili'),
              leading: IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => setState(() => _selectedNotes.clear()),
              ),
              actions: [
                IconButton(
                  icon: Transform.rotate(
                    angle: math.pi, // 180° tersine — paylaş yönü
                    child: const Icon(Icons.reply),
                  ),
                  tooltip: 'Paylaş',
                  onPressed: () {
                    final selected = allNotes
                        .where((n) => _selectedNotes.contains(n.id))
                        .toList();
                    _showShareSheet(selected);
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.delete, color: Colors.red),
                  tooltip: 'Toplu Sil',
                  onPressed: () {
                    for (final id in _selectedNotes) {
                      ref.read(notesProvider.notifier).deleteNote(id);
                    }
                    setState(() => _selectedNotes.clear());
                  },
                ),
              ],
            )
          : AppBar(
              title: _buildSearchBar(),
              actions: [
                IconButton(
                  icon: syncIcon,
                  tooltip: 'Cloud Sync',
                  onPressed: syncState.state == SyncState.syncing
                      ? null
                      : () => ref
                            .read(syncStateProvider.notifier)
                            .sync(full: true),
                ),
                PopupMenuButton<String>(
                  icon: const Icon(Icons.add),
                  tooltip: 'İçe Aktar',
                  onSelected: (value) async {
                    if (value == 'pdf') {
                      PlatformFile? file;
                      try {
                        file = await FilePicker.pickFile(
                          type: FileType.custom,
                          allowedExtensions: ['pdf'],
                        );
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Dosya seçilemedi: $e')),
                          );
                        }
                        return;
                      }

                      if (file == null || file.path == null) {
                        // Kullanıcı dosya seçimini iptal etti.
                        return;
                      }

                      final bool wantsOcr = await _confirmOcrScan();
                      if (!mounted) return;

                      try {
                        final noteId = DateTime.now().millisecondsSinceEpoch
                            .toString();
                        final savedPath = await copyFileToAppStorage(
                          file.path!,
                          noteId,
                        );

                        if (!wantsOcr) {
                          PdfTextIndexService.instance
                              .disableAutoOcrFor(savedPath);
                        }

                        final newNote = model.InknoteModel(
                          id: noteId,
                          title: file.name,
                          strokes: [],
                          createdAt: DateTime.now(),
                          updatedAt: DateTime.now(),
                          pdfPath: savedPath,
                        );
                        ref.read(activeNoteProvider.notifier).setNote(newNote);
                        ref.read(notesProvider.notifier).addNote(newNote);
                        if (mounted) {
                          _openScreen(CanvasScreen(note: newNote));
                        }
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('PDF içe aktarılamadı: $e'),
                              backgroundColor: Colors.red,
                            ),
                          );
                        }
                      }
                    } else if (value == 'image') {
                      final file = await FilePicker.pickFile(
                        type: FileType.image,
                      );

                      if (file != null && file.path != null) {
                        final noteId = DateTime.now().millisecondsSinceEpoch
                            .toString();
                        final savedPath = await copyFileToAppStorage(
                          file.path!,
                          noteId,
                        );
                        final newNote = model.InknoteModel(
                          id: noteId,
                          title: file.name,
                          strokes: [],
                          createdAt: DateTime.now(),
                          updatedAt: DateTime.now(),
                        );

                        final bytes = await File(savedPath).readAsBytes();
                        final decoded = await decodeImageFromList(bytes);
                        final double scaledHeight =
                            (800.0 / decoded.width) * decoded.height;

                        newNote.images.add(
                          model.ImageData(
                            id: DateTime.now().millisecondsSinceEpoch
                                .toString(),
                            path: savedPath,
                            x: 0,
                            y: 50,
                            width: 800,
                            height: scaledHeight,
                          ),
                        );

                        newNote.pageCount = (scaledHeight / 1131.0)
                            .ceil()
                            .clamp(1, 100);
                        ref.read(activeNoteProvider.notifier).setNote(newNote);
                        ref.read(notesProvider.notifier).addNote(newNote);
                        if (mounted) {
                          _openScreen(CanvasScreen(note: newNote));
                        }
                      }
                    }
                  },
                  itemBuilder: (context) => [
                    const PopupMenuItem<String>(
                      value: 'pdf',
                      child: Row(
                        children: [
                          Icon(Icons.picture_as_pdf, color: Colors.redAccent),
                          SizedBox(width: 12),
                          Text(
                            'PDF',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                    const PopupMenuItem<String>(
                      value: 'image',
                      child: Row(
                        children: [
                          Icon(Icons.image, color: Colors.blueAccent),
                          SizedBox(width: 12),
                          Text(
                            'GÖRÜNTÜ',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                IconButton(
                  icon: Badge(
                    isLabelVisible: filter.isActive,
                    child: Icon(
                      filter.isActive
                          ? Icons.filter_alt
                          : Icons.filter_alt_outlined,
                    ),
                  ),
                  tooltip: 'Filtrele',
                  onPressed: _openFilterSheet,
                ),
                IconButton(
                  icon: const Icon(Icons.settings),
                  tooltip: 'Ayarlar',
                  onPressed: () {
                    _openScreen(const SettingsScreen());
                  },
                ),
              ],
            ),
      body: filteredNotes.isEmpty
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    filter.isActive
                        ? 'Filtreye uyan not bulunamadı.'
                        : 'Not bulunamadı. Yeni bir not oluşturun!',
                  ),
                  if (filter.isActive)
                    TextButton(
                      onPressed: () =>
                          setState(() => _filter = const NoteFilter()),
                      child: const Text('Filtreleri temizle'),
                    ),
                ],
              ),
            )
          : Scrollbar(
              child: GridView.builder(
                padding: const EdgeInsets.all(16),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 200,
                  childAspectRatio: 0.7, // A4 roughly
                  crossAxisSpacing: 16,
                  mainAxisSpacing: 16,
                ),
                itemCount: filteredNotes.length,
                itemBuilder: (context, index) {
                  final note = filteredNotes[index];
                  final isSelected = _selectedNotes.contains(note.id);
                  return _NoteCard(
                    note: note,
                    tags: [
                      for (final id in note.tags)
                        if (tagById[id] != null) tagById[id]!,
                    ],
                    isSelected: isSelected,
                    onTap: () {
                      if (_selectedNotes.isNotEmpty) {
                        setState(() {
                          if (isSelected) {
                            _selectedNotes.remove(note.id);
                          } else {
                            _selectedNotes.add(note.id);
                          }
                        });
                      } else {
                        ref.read(activeNoteProvider.notifier).setNote(note);
                        _openScreen(CanvasScreen(note: note));
                      }
                    },
                    onLongPress: () {
                      if (_selectedNotes.isEmpty) {
                        setState(() {
                          _selectedNotes.add(note.id);
                        });
                      }
                    },
                  );
                },
              ),
            ),
      floatingActionButton: FloatingActionButton(
        onPressed: () {
          final newNote = model.InknoteModel(
            id: DateTime.now().millisecondsSinceEpoch.toString(),
            title: 'Yeni Not',
            strokes: [],
            createdAt: DateTime.now(),
            updatedAt: DateTime.now(),
          );
          // activeNoteProvider'ı burada senkron olarak set ediyoruz.
          // Notu henüz notesProvider'a eklemiyoruz; kullanıcı çizim, metin veya dosya
          // eklediğinde otomatik olarak kaydedilecek. Hiçbir şey yapmadan çıkarsa boş not kalmayacak.
          ref.read(activeNoteProvider.notifier).setNote(newNote);
          _openScreen(CanvasScreen(note: newNote));
        },
        child: const Icon(Icons.add),
      ),
    );
  }

  Widget _buildSearchBar() {
    return Container(
      height: 40,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(20),
      ),
      child: TextField(
        controller: _searchController,
        contextMenuBuilder: buildEnlargedTextSelectionToolbar,
        decoration: InputDecoration(
          hintText: 'Notlarda ara (Metin ve El Yazısı)...',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: _searchQuery.isNotEmpty
              ? IconButton(
                  icon: const Icon(Icons.clear, size: 20),
                  onPressed: () {
                    _searchController.clear();
                    setState(() {
                      _searchQuery = '';
                    });
                  },
                )
              : null,
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(vertical: 10),
        ),
        onChanged: (value) {
          setState(() {
            _searchQuery = value;
          });
        },
      ),
    );
  }
}

/// Kart köşesinde etiket renklerini gösterir. Sığmayan etiketler "+N" ile
/// özetlenir; etiket adları filtre panelinde renklerle birlikte görülebilir.
class _TagDots extends StatelessWidget {
  static const int _maxDots = 3;

  final List<NoteTag> tags;

  const _TagDots({required this.tags});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visible = tags.take(_maxDots).toList();
    final hidden = tags.length - visible.length;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final tag in visible)
          Container(
            width: 12,
            height: 12,
            margin: const EdgeInsets.only(left: 4),
            decoration: BoxDecoration(
              color: tag.color,
              shape: BoxShape.circle,
              border: Border.all(color: theme.colorScheme.surface, width: 1.5),
            ),
          ),
        if (hidden > 0)
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Text(
              '+$hidden',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }
}

class _NoteCard extends StatefulWidget {
  final model.InknoteModel note;
  final List<NoteTag> tags;
  final bool isSelected;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  const _NoteCard({
    required this.note,
    required this.tags,
    required this.isSelected,
    required this.onTap,
    required this.onLongPress,
  });

  @override
  State<_NoteCard> createState() => _NoteCardState();
}

class _NoteCardState extends State<_NoteCard> {
  Uint8List? _pdfThumbnail;
  bool _loadingPdf = false;

  @override
  void initState() {
    super.initState();
    _loadPdfThumbnail();
  }

  @override
  void didUpdateWidget(covariant _NoteCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.note.pdfPath != widget.note.pdfPath) {
      _loadPdfThumbnail();
    }
  }

  Future<void> _loadPdfThumbnail() async {
    if (widget.note.pdfPath == null || _loadingPdf) return;
    _loadingPdf = true;
    try {
      final doc = await pdfx.PdfDocument.openFile(widget.note.pdfPath!);
      final page = await doc.getPage(1);
      final pageImage = await page.render(
        width: page.width / 2,
        height: page.height / 2,
        format: pdfx.PdfPageImageFormat.jpeg,
      );
      await page.close();
      if (mounted && pageImage != null) {
        setState(() {
          _pdfThumbnail = pageImage.bytes;
        });
      }
    } catch (e) {
      // PDF could not be loaded — fall back to stroke-only preview
    }
    _loadingPdf = false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final note = widget.note;
    final isSelected = widget.isSelected;

    return Card(
      elevation: 2,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: isSelected
            ? BorderSide(color: theme.colorScheme.primary, width: 3)
            : BorderSide.none,
      ),
      child: InkWell(
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: Stack(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Container(
                    color: theme.colorScheme.surfaceContainerHighest.withValues(
                      alpha: 0.3,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(4.0),
                      child: IgnorePointer(
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            // Önizleme için küçük sanal tuval (280px).
                            // Asıl tuval 800px'dir; 280px kullanmak içeriği
                            // yaklaştırır (zoom in), böylece metin ve çizimler
                            // küçük kartta Samsung Notes gibi belirgin görünür.
                            const thumbCanvas = 280.0;

                            // PDF thumbnail preview
                            if (note.pdfPath != null && _pdfThumbnail != null) {
                              return FittedBox(
                                fit: BoxFit.cover,
                                alignment: Alignment.topCenter,
                                child: SizedBox(
                                  width: thumbCanvas,
                                  height: thumbCanvas,
                                  child: Stack(
                                    children: [
                                      // PDF background
                                      Positioned.fill(
                                        child: Image.memory(
                                          _pdfThumbnail!,
                                          fit: BoxFit.fill,
                                        ),
                                      ),
                                      // Strokes overlay
                                      if (note.strokes.isNotEmpty ||
                                          note.texts.isNotEmpty)
                                        Positioned.fill(
                                          child: CustomPaint(
                                            painter: StrokePainter(
                                              strokes: note.strokes,
                                              texts: note.texts,
                                              currentStroke: null,
                                              backgroundColor: Colors.white,
                                              hasPdf: true,
                                              textScale: 3.0,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              );
                            }

                            // PDF loading placeholder
                            if (note.pdfPath != null && _pdfThumbnail == null) {
                              return Center(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.picture_as_pdf,
                                      size: 40,
                                      color: theme.colorScheme.onSurfaceVariant
                                          .withValues(alpha: 0.5),
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      'PDF',
                                      style: TextStyle(
                                        color: theme
                                            .colorScheme
                                            .onSurfaceVariant
                                            .withValues(alpha: 0.5),
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }

                            // Image thumbnail preview
                            if (note.imagePath != null &&
                                File(note.imagePath!).existsSync()) {
                              return FittedBox(
                                fit: BoxFit.cover,
                                alignment: Alignment.topCenter,
                                child: SizedBox(
                                  width: thumbCanvas,
                                  height: thumbCanvas,
                                  child: Stack(
                                    children: [
                                      Positioned.fill(
                                        child: Image.file(
                                          File(note.imagePath!),
                                          fit: BoxFit.cover,
                                          alignment: Alignment.topCenter,
                                        ),
                                      ),
                                      if (note.strokes.isNotEmpty ||
                                          note.texts.isNotEmpty)
                                        Positioned.fill(
                                          child: CustomPaint(
                                            painter: StrokePainter(
                                              strokes: note.strokes,
                                              texts: note.texts,
                                              currentStroke: null,
                                              backgroundColor:
                                                  Colors.transparent,
                                              hasPdf: true,
                                              textScale: 3.0,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              );
                            }

                            // Regular note preview (strokes + texts)
                            return FittedBox(
                              fit: BoxFit.cover,
                              alignment: Alignment.topCenter,
                              child: SizedBox(
                                width: thumbCanvas,
                                height: thumbCanvas,
                                child: CustomPaint(
                                  painter: StrokePainter(
                                    strokes: note.strokes,
                                    texts: note.texts,
                                    currentStroke: null,
                                    backgroundColor:
                                        theme.brightness == Brightness.dark
                                        ? Colors.black
                                        : Colors.white,
                                    textScale: 3.0,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              note.title,
                              style: theme.textTheme.titleMedium,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${note.updatedAt.day}/${note.updatedAt.month}/${note.updatedAt.year}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      // Etiketler kartın sağ alt köşesinde sabit durur.
                      if (widget.tags.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        _TagDots(tags: widget.tags),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            if (isSelected)
              Positioned(
                top: 8,
                right: 8,
                child: CircleAvatar(
                  radius: 12,
                  backgroundColor: theme.colorScheme.primary,
                  child: const Icon(Icons.check, size: 16, color: Colors.white),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

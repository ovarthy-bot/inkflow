import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../providers/note_providers.dart';
import '../../data/models/inknote_model.dart' as model;
import 'package:pdfx/pdfx.dart' as pdfx;
import '../widgets/canvas_widget.dart';

class TrashScreen extends ConsumerStatefulWidget {
  const TrashScreen({super.key});

  @override
  ConsumerState<TrashScreen> createState() => _TrashScreenState();
}

class _TrashScreenState extends ConsumerState<TrashScreen> {
  final Set<String> _selectedNoteIds = {};

  void _toggleSelection(String id) {
    setState(() {
      if (_selectedNoteIds.contains(id)) {
        _selectedNoteIds.remove(id);
      } else {
        _selectedNoteIds.add(id);
      }
    });
  }

  void _clearSelection() {
    setState(() {
      _selectedNoteIds.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final trashedNotesAsync = ref.watch(trashedNotesProvider);
    final dateFormat = DateFormat('d MMM yyyy, HH:mm');
    final isSelectionMode = _selectedNoteIds.isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        leading: isSelectionMode
            ? IconButton(
                icon: const Icon(Icons.close),
                onPressed: _clearSelection,
              )
            : null,
        title: Text(
          isSelectionMode ? '${_selectedNoteIds.length} Seçildi' : 'Çöp Kutusu',
        ),
        actions: [
          if (isSelectionMode) ...[
            IconButton(
              icon: const Icon(Icons.select_all),
              tooltip: 'Tümünü Seç',
              onPressed: () {
                final notes = ref.read(trashedNotesProvider).value ?? [];
                setState(() {
                  _selectedNoteIds.addAll(notes.map((n) => n.id));
                });
              },
            ),
            IconButton(
              icon: const Icon(Icons.restore),
              tooltip: 'Seçilenleri Geri Yükle',
              onPressed: () async {
                for (final id in _selectedNoteIds) {
                  await ref.read(notesProvider.notifier).restoreNote(id);
                }
                _clearSelection();
                ref.invalidate(trashedNotesProvider);
              },
            ),
            IconButton(
              icon: const Icon(Icons.delete_forever, color: Colors.red),
              tooltip: 'Seçilenleri Sil',
              onPressed: () async {
                final confirmed = await showDialog<bool>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text('Seçilenleri Sil'),
                    content: const Text(
                      'Seçilen notlar kalıcı olarak silinecek. Bu işlem geri alınamaz. Devam edilsin mi?',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('Vazgeç'),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text(
                          'Sil',
                          style: TextStyle(color: Colors.red),
                        ),
                      ),
                    ],
                  ),
                );
                if (confirmed == true) {
                  for (final id in _selectedNoteIds) {
                    await ref
                        .read(notesProvider.notifier)
                        .permanentlyDeleteNote(id);
                  }
                  _clearSelection();
                  ref.invalidate(trashedNotesProvider);
                }
              },
            ),
          ] else ...[
            IconButton(
              icon: const Icon(Icons.select_all),
              tooltip: 'Toplu Seç',
              onPressed: () {
                final notes = ref.read(trashedNotesProvider).value ?? [];
                if (notes.isEmpty) return;
                setState(() {
                  _selectedNoteIds.addAll(notes.map((n) => n.id));
                });
              },
            ),
            IconButton(
              icon: const Icon(Icons.delete_sweep, color: Colors.red),
              tooltip: 'Tümünü Sil',
              onPressed: () async {
                final trashedNotes = ref.read(trashedNotesProvider).value ?? [];
                if (trashedNotes.isEmpty) return;

                final confirmed = await showDialog<bool>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text('Tümünü Sil'),
                    content: const Text(
                      'Çöp kutusundaki tüm notlar kalıcı olarak silinecek. Bu işlem geri alınamaz. Devam edilsin mi?',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('Vazgeç'),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text(
                          'Tümünü Sil',
                          style: TextStyle(color: Colors.red),
                        ),
                      ),
                    ],
                  ),
                );
                if (confirmed == true) {
                  await ref.read(notesProvider.notifier).emptyTrash();
                  ref.invalidate(trashedNotesProvider);
                }
              },
            ),
          ],
        ],
      ),
      body: trashedNotesAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(child: Text('Bir hata oluştu: $err')),
        data: (trashedNotes) {
          if (trashedNotes.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Çöp kutusu boş.\nSildiğiniz notlar burada görünür.',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }

          return GridView.builder(
            padding: const EdgeInsets.all(16),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 200,
              childAspectRatio: 0.62,
              crossAxisSpacing: 16,
              mainAxisSpacing: 16,
            ),
            itemCount: trashedNotes.length,
            itemBuilder: (context, index) {
              final note = trashedNotes[index];
              final isSelected = _selectedNoteIds.contains(note.id);

              return GestureDetector(
                onLongPress: () => _toggleSelection(note.id),
                onTap: isSelectionMode ? () => _toggleSelection(note.id) : null,
                child: Stack(
                  children: [
                    _TrashNoteCard(
                      note: note,
                      dateLabel: note.deletedAt != null
                          ? 'Silindi: ${dateFormat.format(note.deletedAt!)}'
                          : dateFormat.format(note.updatedAt),
                      onRestore: () {
                        ref.read(notesProvider.notifier).restoreNote(note.id);
                        ref.invalidate(trashedNotesProvider);
                      },
                      onDeleteForever: () async {
                        final confirmed = await showDialog<bool>(
                          context: context,
                          builder: (context) => AlertDialog(
                            title: const Text('Kalıcı olarak sil'),
                            content: Text(
                              '"${note.title.isNotEmpty ? note.title : 'Adsız not'}" kalıcı olarak silinsin mi? Bu işlem geri alınamaz.',
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(context, false),
                                child: const Text('Vazgeç'),
                              ),
                              TextButton(
                                onPressed: () => Navigator.pop(context, true),
                                child: const Text(
                                  'Sil',
                                  style: TextStyle(color: Colors.red),
                                ),
                              ),
                            ],
                          ),
                        );
                        if (confirmed == true) {
                          ref
                              .read(notesProvider.notifier)
                              .permanentlyDeleteNote(note.id);
                          ref.invalidate(trashedNotesProvider);
                        }
                      },
                    ),
                    if (isSelected)
                      Positioned.fill(
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.blue.withValues(alpha: 0.3),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.blue, width: 3),
                          ),
                          child: const Align(
                            alignment: Alignment.topLeft,
                            child: Padding(
                              padding: EdgeInsets.all(8.0),
                              child: Icon(
                                Icons.check_circle,
                                color: Colors.blue,
                                size: 28,
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (isSelectionMode && !isSelected)
                      Positioned.fill(
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: Padding(
                              padding: const EdgeInsets.all(8.0),
                              child: Icon(
                                Icons.radio_button_unchecked,
                                color: Colors.grey.shade400,
                                size: 28,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _TrashNoteCard extends StatefulWidget {
  final model.InknoteModel note;
  final String dateLabel;
  final VoidCallback onRestore;
  final VoidCallback onDeleteForever;

  const _TrashNoteCard({
    required this.note,
    required this.dateLabel,
    required this.onRestore,
    required this.onDeleteForever,
  });

  @override
  State<_TrashNoteCard> createState() => _TrashNoteCardState();
}

class _TrashNoteCardState extends State<_TrashNoteCard> {
  Uint8List? _pdfThumbnail;
  bool _loadingPdf = false;

  @override
  void initState() {
    super.initState();
    _loadPdfThumbnail();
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
    } catch (e) {}
    _loadingPdf = false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final note = widget.note;

    return Card(
      elevation: 2,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Column(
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
                      final canvasWidth =
                          MediaQuery.of(context).size.width > 800
                          ? 800.0
                          : MediaQuery.of(context).size.width;

                      if (note.pdfPath != null && _pdfThumbnail != null) {
                        return FittedBox(
                          fit: BoxFit.cover,
                          alignment: Alignment.topCenter,
                          child: SizedBox(
                            width: canvasWidth,
                            height: canvasWidth,
                            child: Stack(
                              children: [
                                Positioned.fill(
                                  child: Image.memory(
                                    _pdfThumbnail!,
                                    fit: BoxFit.fill,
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
                                        backgroundColor: Colors.white,
                                        hasPdf: true,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        );
                      }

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
                                  fontSize: 12,
                                  color: theme.colorScheme.onSurfaceVariant
                                      .withValues(alpha: 0.5),
                                ),
                              ),
                            ],
                          ),
                        );
                      }

                      return FittedBox(
                        fit: BoxFit.cover,
                        alignment: Alignment.topCenter,
                        child: SizedBox(
                          width: canvasWidth,
                          height: canvasWidth,
                          child: CustomPaint(
                            painter: StrokePainter(
                              strokes: note.strokes,
                              texts: note.texts,
                              currentStroke: null,
                              backgroundColor:
                                  theme.brightness == Brightness.dark
                                  ? Colors.black
                                  : Colors.white,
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
            padding: const EdgeInsets.symmetric(
              horizontal: 12.0,
              vertical: 8.0,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  note.title.isNotEmpty ? note.title : 'Adsız not',
                  style: theme.textTheme.titleSmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  widget.dateLabel,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontSize: 10,
                  ),
                  maxLines: 1,
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.restore, size: 20),
                      tooltip: 'Geri Yükle',
                      onPressed: widget.onRestore,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.delete_forever,
                        size: 20,
                        color: Colors.red,
                      ),
                      tooltip: 'Kalıcı Olarak Sil',
                      onPressed: widget.onDeleteForever,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

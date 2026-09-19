import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../widgets/canvas_widget.dart';
import '../../providers/note_providers.dart';
import '../../utils/pdf_exporter.dart';
import '../../utils/file_storage_helper.dart';
import '../../utils/image_manipulation_helper.dart';
import '../../data/models/inknote_model.dart' as model;
import 'package:file_picker/file_picker.dart' as file_picker;

class CanvasScreen extends ConsumerStatefulWidget {
  final model.InknoteModel note;

  const CanvasScreen({super.key, required this.note});

  @override
  ConsumerState<CanvasScreen> createState() => _CanvasScreenState();
}

class _CanvasScreenState extends ConsumerState<CanvasScreen> {
  model.ImageData? _selectedImage;

  @override
  Widget build(BuildContext context) {
    final note = widget.note;

    // Set active note on build so CanvasWidget uses it
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(activeNoteProvider.notifier).setNote(note);
    });

    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) return;
        final currentNote = ref.read(activeNoteProvider) ?? note;
        if (currentNote.isEmptyContent) {
          ref
              .read(notesProvider.notifier)
              .permanentlyDeleteNote(currentNote.id);
          ref.read(activeNoteProvider.notifier).setNote(null);
        }
      },
      child: Scaffold(
        appBar: _selectedImage != null
            ? _buildImageAppBar(context, note)
            : _buildNormalAppBar(context, note),
        body: SafeArea(
          child: CanvasWidget(
            onImageSelected: (image) {
              setState(() => _selectedImage = image);
            },
            onImageAction: (action, image) {
              _handleImageAction(action, image, note);
            },
          ),
        ),
      ),
    );
  }

  AppBar _buildImageAppBar(BuildContext context, model.InknoteModel note) {
    return AppBar(
      leading: IconButton(
        icon: const Icon(Icons.close),
        onPressed: () => setState(() => _selectedImage = null),
      ),
      title: const Text('Görsel Seçili'),
      actions: [
        TextButton(
          onPressed: () => _handleImageAction('cut', _selectedImage!, note),
          child: const Text('Kes', style: TextStyle(color: Colors.white)),
        ),
        TextButton(
          onPressed: () => _handleImageAction('copy', _selectedImage!, note),
          child: const Text('Kopyala', style: TextStyle(color: Colors.white)),
        ),
        TextButton(
          onPressed: ImageManipulationHelper.hasClipboardImage
              ? () => _handleImageAction('paste', _selectedImage!, note)
              : null,
          child: Text(
            'Yapıştır',
            style: TextStyle(
              color: ImageManipulationHelper.hasClipboardImage
                  ? Colors.white
                  : Colors.white38,
            ),
          ),
        ),
        TextButton(
          onPressed: () => _handleImageAction('delete', _selectedImage!, note),
          child: const Text('Sil', style: TextStyle(color: Colors.redAccent)),
        ),
        TextButton(
          onPressed: () => _handleImageAction('crop', _selectedImage!, note),
          child: const Text('Kırp', style: TextStyle(color: Colors.white)),
        ),
        PopupMenuButton<String>(
          onSelected: (val) => _handleImageAction(val, _selectedImage!, note),
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'flip_h', child: Text('Yatay Çevir')),
            const PopupMenuItem(value: 'flip_v', child: Text('Dikey Çevir')),
          ],
        ),
      ],
    );
  }

  AppBar _buildNormalAppBar(BuildContext context, model.InknoteModel note) {
    return AppBar(
      title: TextField(
        controller: TextEditingController(text: note.title)
          ..selection = TextSelection.collapsed(offset: note.title.length),
        decoration: const InputDecoration(
          border: InputBorder.none,
          hintText: 'Note Title',
        ),
        style: Theme.of(
          context,
        ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
        onChanged: (value) {
          note.title = value;
          note.updatedAt = DateTime.now();
          ref.read(notesProvider.notifier).updateNote(note);
        },
      ),
      actions: [
        PopupMenuButton<String>(
          icon: const Icon(Icons.add),
          tooltip: 'İçe Aktar',
          onSelected: (value) async {
            if (value == 'pdf') {
              final file = await file_picker.FilePicker.pickFile(
                type: file_picker.FileType.custom,
                allowedExtensions: ['pdf'],
              );
              if (file != null && file.path != null) {
                final savedPath = await copyFileToAppStorage(
                  file.path!,
                  note.id,
                );
                note.pdfPath = savedPath;
                note.imagePath = null;
                note.updatedAt = DateTime.now();
                ref.read(notesProvider.notifier).updateNote(note);
                ref.read(activeNoteProvider.notifier).setNote(note);
              }
            } else if (value == 'image') {
              final file = await file_picker.FilePicker.pickFile(
                type: file_picker.FileType.image,
              );
              if (file != null && file.path != null) {
                final savedPath = await copyFileToAppStorage(
                  file.path!,
                  note.id,
                );

                final bytes = await File(savedPath).readAsBytes();
                final decoded = await decodeImageFromList(bytes);
                final double scaledHeight =
                    (800.0 / decoded.width) * decoded.height;

                note.images.add(
                  model.ImageData(
                    id: DateTime.now().millisecondsSinceEpoch.toString(),
                    path: savedPath,
                    x: 0,
                    y: 50,
                    width: 800,
                    height: scaledHeight,
                  ),
                );

                // Increase page count if needed
                final neededPages = (scaledHeight / 1131.0).ceil();
                if (neededPages > note.pageCount) {
                  note.pageCount = neededPages;
                }

                note.pdfPath = null;
                note.updatedAt = DateTime.now();
                ref.read(notesProvider.notifier).updateNote(note);
                ref.read(activeNoteProvider.notifier).setNote(note);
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
                  Text('PDF', style: TextStyle(fontWeight: FontWeight.w600)),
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
          icon: const Icon(Icons.delete_outline),
          tooltip: 'Notu Sil',
          onPressed: () async {
            final confirmed = await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Notu sil'),
                content: const Text(
                  'Bu not çöp kutusuna taşınacak. Devam edilsin mi?',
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
              ref.read(notesProvider.notifier).deleteNote(note.id);
              ref.read(activeNoteProvider.notifier).setNote(null);
              if (context.mounted) Navigator.pop(context);
            }
          },
        ),
        PopupMenuButton<String>(
          icon: const Icon(Icons.share),
          tooltip: 'Paylaş',
          onSelected: (value) async {
            if (value == 'pdf') {
              await InknoteModelPdfExporter.showExportDialog(context, note);
            } else if (value == 'text') {
              await InknoteModelPdfExporter.exportNoteToText(note);
            }
          },
          itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
            const PopupMenuItem<String>(
              value: 'text',
              child: Row(
                children: [
                  Icon(Icons.text_snippet_outlined),
                  SizedBox(width: 8),
                  Text('Metin Olarak Paylaş'),
                ],
              ),
            ),
            const PopupMenuItem<String>(
              value: 'pdf',
              child: Row(
                children: [
                  Icon(Icons.picture_as_pdf_outlined),
                  SizedBox(width: 8),
                  Text('PDF Olarak Paylaş'),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  void _handleImageAction(
    String action,
    model.ImageData image,
    model.InknoteModel note,
  ) {
    switch (action) {
      case 'copy':
        ImageManipulationHelper.copyImage(image);
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('Görsel kopyalandı')));
          setState(() {}); // refresh to enable Yapıştır button
        }
        break;

      case 'cut':
        ImageManipulationHelper.copyImage(image);
        note.images.removeWhere((i) => i.id == image.id);
        note.updatedAt = DateTime.now();
        ref.read(notesProvider.notifier).updateNote(note);
        ref.read(activeNoteProvider.notifier).setNote(note);
        setState(() => _selectedImage = null);
        break;

      case 'paste':
        final pasted = ImageManipulationHelper.pasteImage(
          Offset(image.x + 30, image.y + 30),
        );
        if (pasted != null) {
          note.images.add(pasted);
          note.updatedAt = DateTime.now();
          ref.read(notesProvider.notifier).updateNote(note);
          ref.read(activeNoteProvider.notifier).setNote(note);
        }
        break;

      case 'delete':
        note.images.removeWhere((i) => i.id == image.id);
        note.updatedAt = DateTime.now();
        ref.read(notesProvider.notifier).updateNote(note);
        ref.read(activeNoteProvider.notifier).setNote(note);
        setState(() => _selectedImage = null);
        break;

      case 'crop':
        // Show crop dialog (basic version)
        _showCropDialog(image, note);
        break;
    }
  }

  void _showCropDialog(model.ImageData image, model.InknoteModel note) {
    Rect cropRect = Rect.fromLTWH(0, 0, image.width, image.height);

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              contentPadding: const EdgeInsets.all(8),
              title: const Text('Görseli Kırp'),
              content: SizedBox(
                width: 300,
                height: 300,
                child: Stack(
                  children: [
                    Image.file(File(image.path), fit: BoxFit.fill),
                    Positioned.fromRect(
                      rect: Rect.fromLTWH(
                        cropRect.left / image.width * 300,
                        cropRect.top / image.height * 300,
                        cropRect.width / image.width * 300,
                        cropRect.height / image.height * 300,
                      ),
                      child: GestureDetector(
                        onPanUpdate: (details) {
                          setDialogState(() {
                            final newW =
                                (cropRect.width +
                                        details.delta.dx / 300 * image.width)
                                    .clamp(50.0, image.width - cropRect.left);
                            final newH =
                                (cropRect.height +
                                        details.delta.dy / 300 * image.height)
                                    .clamp(50.0, image.height - cropRect.top);
                            cropRect = Rect.fromLTWH(
                              cropRect.left,
                              cropRect.top,
                              newW,
                              newH,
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
                      image.path,
                      cropRect,
                      Size(image.width, image.height),
                    );
                    final idx = note.images.indexWhere((i) => i.id == image.id);
                    if (idx != -1) {
                      note.images[idx].path = newPath;
                      note.images[idx].width = cropRect.width;
                      note.images[idx].height = cropRect.height;
                      note.updatedAt = DateTime.now();
                      ref.read(notesProvider.notifier).updateNote(note);
                      ref.read(activeNoteProvider.notifier).setNote(note);
                    }
                    setState(() => _selectedImage = null);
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

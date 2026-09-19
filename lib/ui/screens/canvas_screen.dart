import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../widgets/canvas_widget.dart';
import '../../providers/note_providers.dart';
import '../../utils/pdf_exporter.dart';
import '../../utils/file_storage_helper.dart';
import '../../data/models/inknote_model.dart' as model;
import 'package:file_picker/file_picker.dart' as file_picker;

class CanvasScreen extends ConsumerWidget {
  final model.InknoteModel note;

  const CanvasScreen({super.key, required this.note});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
        appBar: AppBar(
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
        ),
        body: const SafeArea(child: CanvasWidget()),
      ),
    );
  }
}

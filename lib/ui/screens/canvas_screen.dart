import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../widgets/canvas_widget.dart';
import '../widgets/voice/voice_notes_section.dart';
import '../../providers/note_providers.dart';
import '../../utils/pdf_exporter.dart';
import '../../utils/file_storage_helper.dart';
import '../../utils/text_selection_toolbar_helper.dart';
import '../../data/models/inknote_model.dart' as model;
import 'package:file_picker/file_picker.dart' as file_picker;
import '../widgets/reminder_sheet.dart';
import '../widgets/note_tag_sheet.dart';
import '../widgets/folder_sheets.dart';

class CanvasScreen extends ConsumerStatefulWidget {
  final model.InknoteModel note;

  const CanvasScreen({super.key, required this.note});

  @override
  ConsumerState<CanvasScreen> createState() => _CanvasScreenState();
}

class _CanvasScreenState extends ConsumerState<CanvasScreen> {
  // Kalıcı controller/focus: başlık her tuş vuruşunda notesProvider'ı
  // güncellediği ve bu widget notesProvider'ı izlediği için, controller
  // build() içinde satır-içi oluşturulsaydı HER tuş vuruşunda YENİDEN
  // yaratılırdı. Bu da EditableText'in altındaki TextInputConnection'ı her
  // seferinde sıfırlardı (composing/selection durumu kaybolur) — bazı
  // klavyelerde (ör. Samsung) bunun sonucu, Backspace'in bir sonraki
  // senkronizasyona kadar (bir Enter/newline ile) tepki vermemesidir.
  // Controller artık State'te YAŞAR, sadece dış bir kaynaktan (ör. senkron)
  // title değiştiğinde ve alan aktif olarak odakta DEĞİLKEN senkronize edilir
  // — böylece kullanıcı yazarken imleç sıçramaz/IME durumu bozulmaz.
  late final TextEditingController _titleController;
  final FocusNode _titleFocusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.note.title)
      ..selection = TextSelection.collapsed(offset: widget.note.title.length);
  }

  @override
  void dispose() {
    _titleController.dispose();
    _titleFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final baseNote = widget.note;
    // notesProvider'daki güncel not: audioNotes gibi CanvasWidget dışında
    // (bu ekranın kendi ağacında) yapılan mutasyonların anında görünmesi
    // için activeNoteProvider yerine bunu izliyoruz. activeNoteProvider aynı
    // referansla setNote() çağrıldığında (var olan tüm İçe Aktar akışlarında
    // olduğu gibi) değişiklik bildirmiyor; notesProvider ise updateNote()
    // her seferinde yeni bir liste ataması yaptığından güvenilir şekilde
    // bildirim yapıyor.
    final notes = ref.watch(notesProvider);
    final note = notes.firstWhere(
      (n) => n.id == baseNote.id,
      orElse: () => baseNote,
    );

    // Title dışarıdan (senkron, başka bir ekran) değiştiyse controller'ı
    // güncelle — ama SADECE alan odakta değilken, yoksa kullanıcı yazarken
    // imleç başa sıçrar/IME durumu bozulur. Kendi onChanged'ımızın tetiklediği
    // güncellemede controller.text zaten note.title'la aynıdır, no-op.
    if (!_titleFocusNode.hasFocus && _titleController.text != note.title) {
      _titleController.value = TextEditingValue(
        text: note.title,
        selection: TextSelection.collapsed(offset: note.title.length),
      );
    }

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
        appBar: _buildNormalAppBar(context, note),
        body: SafeArea(
          child: Column(
            children: [
              VoiceNotesSection(note: note),
              const Expanded(child: CanvasWidget()),
            ],
          ),
        ),
      ),
    );
  }

  AppBar _buildNormalAppBar(BuildContext context, model.InknoteModel note) {
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final compactDensity = narrow ? VisualDensity.compact : null;
    return AppBar(
      titleSpacing: narrow ? 0 : null,
      // Varsayılan 56dp tek satırlık başlık, uzun başlıklar sarmalandığında
      // (aşağıdaki maxLines:2) ikinci satırı kırpar. Sarmalanan başlığa yer
      // açmak için standart yüksekliğe bir satır payı eklenir.
      toolbarHeight: kToolbarHeight + 28,
      title: TextField(
        controller: _titleController,
        focusNode: _titleFocusNode,
        // Samsung Notes tarzı: uzun başlık yan tarafa taşmak/kırpılmak
        // yerine ikinci satıra sarmalanır.
        maxLines: 2,
        minLines: 1,
        textInputAction: TextInputAction.done,
        // Bkz. CanvasWidget'taki metin kutusu TextField'ı: bazı Android
        // klavyeleri sözlükte olmayan kelimeleri düzeltmeye çalışırken
        // Backspace'i composing bölgesinde yutabiliyor.
        autocorrect: false,
        enableSuggestions: false,
        contextMenuBuilder: buildEnlargedTextSelectionToolbar,
        decoration: const InputDecoration(
          border: InputBorder.none,
          hintText: 'Note Title',
          isDense: true,
        ),
        style: Theme.of(
          context,
        ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
        onSubmitted: (_) => _titleFocusNode.unfocus(),
        onChanged: (value) {
          note.title = value;
          note.updatedAt = DateTime.now();
          ref.read(notesProvider.notifier).updateNote(note);
        },
      ),
      actions: [
        IconButton(
          icon: Icon(
            ref.watch(canvasReadOnlyProvider)
                ? Icons.edit_outlined
                : Icons.visibility_outlined,
          ),
          tooltip: ref.watch(canvasReadOnlyProvider)
              ? 'Düzenlemeye geç'
              : 'Okuma moduna geç',
          visualDensity: compactDensity,
          onPressed: () => ref.read(canvasReadOnlyProvider.notifier).toggle(),
        ),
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
          visualDensity: compactDensity,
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
        // Diğer eylemler (Samsung Notes tarzı): Etiketle, Hatırlatmaya Ekle,
        // Ara ve Paylaş seçenekleri burada tek bir açılır menüde toplanır —
        // başlık alanına daha fazla yatay yer bırakmak için (bkz. requirements).
        PopupMenuButton<String>(
          icon: const Icon(Icons.more_vert),
          tooltip: 'Diğer',
          onSelected: (value) async {
            switch (value) {
              case 'tag':
                if (context.mounted) showNoteTagSheet(context, note);
                break;
              case 'folder':
                {
                  final choice = await showFolderPickerSheet(
                    context,
                    currentFolderId: note.folderId,
                  );
                  if (choice != null) {
                    ref
                        .read(notesProvider.notifier)
                        .moveToFolder(note, choice.folderId);
                  }
                  break;
                }
              case 'reminder':
                if (context.mounted) showReminderSheet(context, note);
                break;
              case 'search':
                ref.read(canvasSearchRequestProvider.notifier).request();
                break;
              case 'share_text':
                await InknoteModelPdfExporter.exportNoteToText(note);
                break;
              case 'share_pdf':
                if (context.mounted) {
                  await InknoteModelPdfExporter.showExportDialog(context, note);
                }
                break;
              case 'share_image':
                if (context.mounted) {
                  await InknoteModelPdfExporter.exportNoteToImage(
                    context,
                    note,
                  );
                }
                break;
            }
          },
          itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
            PopupMenuItem<String>(
              value: 'tag',
              child: Row(
                children: [
                  Icon(note.tags.isEmpty ? Icons.label_outline : Icons.label),
                  const SizedBox(width: 12),
                  const Text('Etiketle'),
                ],
              ),
            ),
            PopupMenuItem<String>(
              value: 'folder',
              child: Row(
                children: [
                  Icon(
                    note.folderId == null
                        ? Icons.drive_file_move_outline
                        : Icons.folder,
                  ),
                  const SizedBox(width: 12),
                  const Text('Klasöre taşı'),
                ],
              ),
            ),
            PopupMenuItem<String>(
              value: 'reminder',
              child: Row(
                children: [
                  Icon(
                    note.reminders.isEmpty
                        ? Icons.notifications_none
                        : Icons.notifications_active,
                  ),
                  const SizedBox(width: 12),
                  const Text('Hatırlatmaya Ekle'),
                ],
              ),
            ),
            const PopupMenuItem<String>(
              value: 'search',
              child: Row(
                children: [
                  Icon(Icons.search),
                  SizedBox(width: 12),
                  Text('Ara'),
                ],
              ),
            ),
            const PopupMenuDivider(),
            const PopupMenuItem<String>(
              value: 'share_text',
              child: Row(
                children: [
                  Icon(Icons.text_snippet_outlined),
                  SizedBox(width: 12),
                  Text('Metin Olarak Paylaş'),
                ],
              ),
            ),
            const PopupMenuItem<String>(
              value: 'share_pdf',
              child: Row(
                children: [
                  Icon(Icons.picture_as_pdf_outlined),
                  SizedBox(width: 12),
                  Text('PDF Olarak Paylaş'),
                ],
              ),
            ),
            const PopupMenuItem<String>(
              value: 'share_image',
              child: Row(
                children: [
                  Icon(Icons.image_outlined),
                  SizedBox(width: 12),
                  Text('Resim Olarak Paylaş'),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}

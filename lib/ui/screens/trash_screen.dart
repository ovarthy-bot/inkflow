import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../providers/note_providers.dart';
import '../../data/models/inknote_model.dart' as model;

class TrashScreen extends ConsumerWidget {
  const TrashScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final trashedNotesAsync = ref.watch(trashedNotesProvider);
    final dateFormat = DateFormat('d MMM yyyy, HH:mm');

    return Scaffold(
      appBar: AppBar(
        title: const Text('Çöp Kutusu'),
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

          return ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: trashedNotes.length,
            separatorBuilder: (context, index) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final note = trashedNotes[index];
              return _TrashNoteTile(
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
                          child: const Text('Sil', style: TextStyle(color: Colors.red)),
                        ),
                      ],
                    ),
                  );
                  if (confirmed == true) {
                    ref.read(notesProvider.notifier).permanentlyDeleteNote(note.id);
                    ref.invalidate(trashedNotesProvider);
                  }
                },
              );
            },
          );
        },
      ),
    );
  }
}

class _TrashNoteTile extends StatelessWidget {
  final model.InknoteModel note;
  final String dateLabel;
  final VoidCallback onRestore;
  final VoidCallback onDeleteForever;

  const _TrashNoteTile({
    required this.note,
    required this.dateLabel,
    required this.onRestore,
    required this.onDeleteForever,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: ListTile(
        leading: const Icon(Icons.delete_outline),
        title: Text(
          note.title.isNotEmpty ? note.title : 'Adsız not',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(dateLabel),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: const Icon(Icons.restore),
              tooltip: 'Geri Yükle',
              onPressed: onRestore,
            ),
            IconButton(
              icon: const Icon(Icons.delete_forever, color: Colors.red),
              tooltip: 'Kalıcı Olarak Sil',
              onPressed: onDeleteForever,
            ),
          ],
        ),
      ),
    );
  }
}

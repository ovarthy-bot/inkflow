import re

def process_file():
    with open('lib/ui/screens/trash_screen.dart', 'r', encoding='utf-8') as f:
        content = f.read()

    new_class = """class TrashScreen extends ConsumerStatefulWidget {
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
        title: Text(isSelectionMode ? '${_selectedNoteIds.length} Seçildi' : 'Çöp Kutusu'),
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
                    content: const Text('Seçilen notlar kalıcı olarak silinecek. Bu işlem geri alınamaz. Devam edilsin mi?'),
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
                  for (final id in _selectedNoteIds) {
                    await ref.read(notesProvider.notifier).permanentlyDeleteNote(id);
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
                    content: const Text('Çöp kutusundaki tüm notlar kalıcı olarak silinecek. Bu işlem geri alınamaz. Devam edilsin mi?'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('Vazgeç'),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('Tümünü Sil', style: TextStyle(color: Colors.red)),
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
                  'Çöp kutusu boş.\\nSildiğiniz notlar burada görünür.',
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
                    ),
                    if (isSelected)
                      Positioned.fill(
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.blue.withOpacity(0.3),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.blue, width: 3),
                          ),
                          child: const Align(
                            alignment: Alignment.topLeft,
                            child: Padding(
                              padding: EdgeInsets.all(8.0),
                              child: Icon(Icons.check_circle, color: Colors.blue, size: 28),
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
                              child: Icon(Icons.radio_button_unchecked, color: Colors.grey.shade400, size: 28),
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
}"""

    # We will replace from class TrashScreen extends ConsumerWidget to the end of its build method.
    # The build method ends at line 122.
    
    start_idx = content.find("class TrashScreen extends ConsumerWidget {")
    end_idx = content.find("class _TrashNoteCard extends StatefulWidget {")
    
    if start_idx != -1 and end_idx != -1:
        new_content = content[:start_idx] + new_class + "\n\n" + content[end_idx:]
        with open('lib/ui/screens/trash_screen.dart', 'w', encoding='utf-8') as f:
            f.write(new_content)
        print("Success")
    else:
        print("Could not find start or end index")

if __name__ == '__main__':
    process_file()

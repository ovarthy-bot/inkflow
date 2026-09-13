import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/note_providers.dart';
import '../../data/models/note_model.dart';
import '../widgets/canvas_widget.dart';
import 'canvas_screen.dart';
import 'settings_screen.dart';
import '../../utils/pdf_exporter.dart';
import 'package:file_picker/file_picker.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Tüm notları al ve tarihe göre yeniden eskiye sırala
    final allNotes = ref.watch(notesProvider).toList()
      ..sort((a, b) => b.lastModified.compareTo(a.lastModified));

    // Arama filtresi: Başlıkta veya içerikte (metinler veya OCR content) arama yap
    final filteredNotes = allNotes.where((note) {
      if (_searchQuery.isEmpty) return true;
      
      final query = _searchQuery.toLowerCase();
      final titleMatch = note.title.toLowerCase().contains(query);
      final textMatch = note.texts.any((t) => t.text.toLowerCase().contains(query));
      final contentMatch = note.content.toLowerCase().contains(query);
      
      return titleMatch || textMatch || contentMatch;
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: _buildSearchBar(),
        actions: [
          IconButton(
            icon: const Icon(Icons.picture_as_pdf),
            tooltip: 'PDF İçe Aktar',
            onPressed: () async {
              final file = await FilePicker.pickFile(
                type: FileType.custom,
                allowedExtensions: ['pdf'],
              );
              
              if (file != null && file.path != null) {
                final newNote = Note(
                  id: DateTime.now().millisecondsSinceEpoch.toString(),
                  title: file.name,
                  strokes: [],
                  lastModified: DateTime.now(),
                  pdfPath: file.path,
                );
                ref.read(notesProvider.notifier).addNote(newNote);
                if (mounted) {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => CanvasScreen(note: newNote),
                    ),
                  );
                }
              }
            },
          ),
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: 'Ayarlar',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => const SettingsScreen()),
              );
            },
          ),
        ],
      ),
      body: filteredNotes.isEmpty
          ? const Center(child: Text('Not bulunamadı. Yeni bir not oluşturun!'))
          : GridView.builder(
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
                return _NoteCard(
                  note: note,
                  onDelete: () {
                    ref.read(notesProvider.notifier).deleteNote(note.id);
                  },
                );
              },
            ),
      floatingActionButton: FloatingActionButton(
        onPressed: () {
          final newNote = Note(
            id: DateTime.now().millisecondsSinceEpoch.toString(),
            title: 'Yeni Not',
            strokes: [],
            lastModified: DateTime.now(),
          );
          ref.read(notesProvider.notifier).addNote(newNote);
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => CanvasScreen(note: newNote),
            ),
          );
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

class _NoteCard extends StatelessWidget {
  final Note note;
  final VoidCallback onDelete;
  
  const _NoteCard({required this.note, required this.onDelete});

  void _showOptions(BuildContext context) {
    showModalBottomSheet(
      context: context,
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.picture_as_pdf),
                title: const Text('PDF Olarak Paylaş'),
                onTap: () {
                  Navigator.pop(context);
                  NoteExporter.exportNoteToPdf(note);
                },
              ),
              ListTile(
                leading: const Icon(Icons.text_snippet),
                title: const Text('Metin Olarak Paylaş'),
                onTap: () {
                  Navigator.pop(context);
                  NoteExporter.exportNoteToText(note);
                },
              ),
              ListTile(
                leading: const Icon(Icons.delete, color: Colors.red),
                title: const Text('Sil', style: TextStyle(color: Colors.red)),
                onTap: () {
                  Navigator.pop(context);
                  onDelete();
                },
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    
    return Card(
      elevation: 2,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => CanvasScreen(note: note),
            ),
          );
        },
        onLongPress: () => _showOptions(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Container(
                color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
                child: Padding(
                  padding: const EdgeInsets.all(4.0),
                  child: IgnorePointer(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final canvasWidth = MediaQuery.of(context).size.width > 800 
                            ? 800.0 
                            : MediaQuery.of(context).size.width;
                        
                        return FittedBox(
                          fit: BoxFit.cover,
                          alignment: Alignment.topCenter,
                          child: SizedBox(
                            width: canvasWidth,
                            height: canvasWidth, // Square aspect ratio for the top portion
                            child: CustomPaint(
                              painter: StrokePainter(
                                strokes: note.strokes,
                                texts: note.texts,
                                currentStroke: null,
                                backgroundColor: theme.brightness == Brightness.dark 
                                    ? Colors.black 
                                    : Colors.white,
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
            Padding(
               padding: const EdgeInsets.all(12),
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
                    '${note.lastModified.day}/${note.lastModified.month}/${note.lastModified.year}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

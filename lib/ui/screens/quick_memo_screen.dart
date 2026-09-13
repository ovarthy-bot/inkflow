import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/note_providers.dart';
import '../../data/models/note_model.dart';
import '../widgets/canvas_widget.dart';
import 'package:intl/intl.dart';

class QuickMemoScreen extends ConsumerStatefulWidget {
  const QuickMemoScreen({super.key});

  @override
  ConsumerState<QuickMemoScreen> createState() => _QuickMemoScreenState();
}

class _QuickMemoScreenState extends ConsumerState<QuickMemoScreen> with WidgetsBindingObserver {
  bool _isSaved = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    
    // Create a new empty note specifically for this session
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final now = DateTime.now();
      final title = 'Quick Memo - ${DateFormat('MMM dd, HH:mm').format(now)}';
      
      final memo = Note(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        title: title,
        lastModified: now,
        strokes: [],
      );
      
      ref.read(notesProvider.notifier).addNote(memo);
      ref.read(activeNoteProvider.notifier).state = memo;
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      _saveAndExit();
    }
  }

  void _saveAndExit() {
    if (_isSaved) return; // Prevent double saving
    
    final activeNote = ref.read(activeNoteProvider);
    if (activeNote != null && activeNote.strokes.isNotEmpty) {
      // Force an immediate save since app is going to background
      ref.read(notesProvider.notifier).updateNote(activeNote);
    }
    
    _isSaved = true;
    
    // Exit app completely
    if (Platform.isAndroid || Platform.isIOS) {
      SystemNavigator.pop();
    } else {
      exit(0);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black, // Minimalist black background
      body: SafeArea(
        child: Column(
          children: [
            // Minimalist Top Bar
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
              color: Colors.black,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Quick Memo',
                    style: TextStyle(
                      color: Colors.white54,
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  ElevatedButton.icon(
                    onPressed: _saveAndExit,
                    icon: const Icon(Icons.check, size: 18),
                    label: const Text('Save & Exit'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.white24,
                      foregroundColor: Colors.white,
                      elevation: 0,
                    ),
                  ),
                ],
              ),
            ),
            
            // Canvas (Full screen)
            const Expanded(
              child: CanvasWidget(isMinimal: true),
            ),
          ],
        ),
      ),
    );
  }
}

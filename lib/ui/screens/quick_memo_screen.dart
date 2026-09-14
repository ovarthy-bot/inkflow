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

class _QuickMemoScreenState extends ConsumerState<QuickMemoScreen>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  bool _isSaved = false;
  bool _showSavedOverlay = false;

  late final AnimationController _overlayController;
  late final Animation<double> _scaleAnim;
  late final Animation<double> _fadeAnim;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    // Overlay animation setup
    _overlayController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    );

    _scaleAnim = CurvedAnimation(
      parent: _overlayController,
      curve: Curves.elasticOut,
    );

    _fadeAnim = CurvedAnimation(
      parent: _overlayController,
      curve: Curves.easeIn,
    );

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
      ref.read(activeNoteProvider.notifier).setNote(memo);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _overlayController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // S-Pen yuvaya girince Android uygulamayı paused/inactive yapar
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      _showSavedAnimationAndExit();
    }
  }

  /// Notu kaydeder, "Not Kaydedildi" animasyonunu gösterir ve ekranı kapatır.
  Future<void> _showSavedAnimationAndExit() async {
    if (_isSaved) return; // Çift kayıtı önle
    _isSaved = true;

    // Notu kaydet
    final activeNote = ref.read(activeNoteProvider);
    if (activeNote != null && activeNote.strokes.isNotEmpty) {
      ref.read(notesProvider.notifier).updateNote(activeNote);
    }

    // Animasyonu göster
    if (mounted) {
      setState(() => _showSavedOverlay = true);
      await _overlayController.forward();
    }

    // Animasyon bitti, kısa bekleme sonra kapat
    await Future.delayed(const Duration(milliseconds: 900));

    // Fade out
    if (mounted) {
      await _overlayController.reverse();
    }

    // Uygulamayı kapat
    if (Platform.isAndroid || Platform.isIOS) {
      SystemNavigator.pop();
    } else {
      exit(0);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          // Ana içerik
          SafeArea(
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
                        onPressed: _showSavedAnimationAndExit,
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

          // "Not Kaydedildi" Overlay Animasyonu
          if (_showSavedOverlay)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  color: Colors.black.withValues(alpha: 0.55),
                  child: Center(
                    child: FadeTransition(
                      opacity: _fadeAnim,
                      child: ScaleTransition(
                        scale: _scaleAnim,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 40,
                            vertical: 32,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(28),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.18),
                              width: 1.5,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.greenAccent.withValues(alpha: 0.15),
                                blurRadius: 48,
                                spreadRadius: 8,
                              ),
                            ],
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // Checkmark icon with glow
                              Container(
                                width: 72,
                                height: 72,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Colors.greenAccent.withValues(alpha: 0.15),
                                  border: Border.all(
                                    color: Colors.greenAccent.withValues(alpha: 0.6),
                                    width: 2,
                                  ),
                                ),
                                child: const Icon(
                                  Icons.check_rounded,
                                  color: Colors.greenAccent,
                                  size: 40,
                                ),
                              ),
                              const SizedBox(height: 20),
                              const Text(
                                'Not Kaydedildi',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.5,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Ekran kapatılıyor...',
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.5),
                                  fontSize: 14,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/note_providers.dart';
import '../../data/models/inknote_model.dart' as model;
import '../widgets/canvas_widget.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../main.dart';

class QuickMemoScreen extends ConsumerStatefulWidget {
  const QuickMemoScreen({super.key});

  @override
  ConsumerState<QuickMemoScreen> createState() => _QuickMemoScreenState();
}

class _QuickMemoScreenState extends ConsumerState<QuickMemoScreen>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  bool _isSaved = false;
  bool _showSavedOverlay = false;
  StreamSubscription<String>? _spenSub;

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

    // Native tarafa (SPenReceiver) memo ekranının aktif olduğunu bildir.
    // S Pen yuvaya takıldığında ekranın otomatik kapatılması SADECE bu
    // ekran aktifken (bu flag true iken) tetiklenmeli.
    _setMemoScreenActiveFlag(true);

    // Create a new empty note specifically for this session
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final now = DateTime.now();
      final title = 'Quick Memo - ${DateFormat('MMM dd, HH:mm').format(now)}';

      final memo = model.InknoteModel(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        title: title,
        createdAt: now,
        updatedAt: now,
        strokes: [],
      );

      // Not: memo burada kasıtlı olarak notesProvider'a (repository'ye)
      // henüz eklenmiyor / kaydedilmiyor. Sadece aktif not olarak
      // ayarlanıyor. İçine bir şey çizilir/yazılırsa _showSavedAnimationAndExit
      // içinde gerçek kayıt yapılır; hiçbir şey girilmeden çıkılırsa hiç
      // diske yazılmamış olur (boş not kaydedilmez).
      ref.read(activeNoteProvider.notifier).setNote(memo);
    });

    _spenSub = spenEvents.stream.listen((event) {
      if (event == 'onSPenDocked') {
        _showSavedAnimationAndExit();
      }
    });
  }

  @override
  void dispose() {
    _spenSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _overlayController.dispose();
    // Memo ekranı artık aktif değil — S Pen takıldığında bir daha bu
    // ekrandan dolayı otomatik ekran kapatma tetiklenmesin.
    _setMemoScreenActiveFlag(false);
    super.dispose();
  }

  Future<void> _setMemoScreenActiveFlag(bool active) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('isMemoScreenActive', active);
    } catch (_) {
      // Ayar yazılamazsa (ör. hızlı ardışık dispose/init), sessizce geç —
      // native taraf en kötü ihtimalle bir sonraki S Pen olayında
      // güncellenmiş değeri okuyacaktır.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // S-Pen yuvaya girince Android uygulamayı paused/inactive yapar
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _showSavedAnimationAndExit();
    }
  }

  /// Notu kaydeder, "Not Kaydedildi" animasyonunu gösterir ve ekranı kapatır.
  Future<void> _showSavedAnimationAndExit() async {
    if (_isSaved) return; // Çift kayıtı önle
    _isSaved = true;

    // Notu kaydet — yalnızca içinde gerçek bir içerik varsa (çizim, metin
    // veya eklenmiş bir PDF/görsel). Hiçbir şey girilmediyse hiç kayıt yapılmaz ve animasyon gösterilmez.
    final activeNote = ref.read(activeNoteProvider);
    final hasContent = activeNote != null && !activeNote.isEmptyContent;

    if (hasContent) {
      ref.read(notesProvider.notifier).updateNote(activeNote);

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
    }

    // Ekranı kapat ve uygulamadan çık
    if (Platform.isAndroid) {
      try {
        await spenChannel.invokeMethod('lockDeviceAndExit');
      } catch (e) {
        SystemNavigator.pop();
      }
    } else if (Platform.isIOS) {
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
            child: const CanvasWidget(
              isMinimal: true,
              overrideBackgroundColor: Colors.black,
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
                                color: Colors.greenAccent.withValues(
                                  alpha: 0.15,
                                ),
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
                                  color: Colors.greenAccent.withValues(
                                    alpha: 0.15,
                                  ),
                                  border: Border.all(
                                    color: Colors.greenAccent.withValues(
                                      alpha: 0.6,
                                    ),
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

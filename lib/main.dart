import 'dart:io';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'ui/screens/home_screen.dart';
import 'ui/screens/quick_memo_screen.dart';
import 'package:quick_actions/quick_actions.dart';
import 'providers/settings_provider.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'dart:async';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';
import 'package:path/path.dart' as p;
import 'data/models/inknote_model.dart' as model;
import 'providers/note_providers.dart';
import 'ui/screens/canvas_screen.dart';
import 'utils/file_storage_helper.dart';
import 'services/reminder_service.dart';

const MethodChannel spenChannel = MethodChannel('inkflow/spen_events');
final StreamController<String> spenEvents =
    StreamController<String>.broadcast();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Windows'a özgü: bazı dijitizer/sürücü kombinasyonlarında (örn. Samsung
  // Galaxy Book S-Pen) kalem, ekranın yenileme hızıyla örtüşmeyen bir
  // frekansta pointer event üretir; bu da UI thread'de çizim takılmasına
  // (stutter) yol açar. GestureBinding'in resampling özelliği, ham pointer
  // örneklerini kaybetmeden event işlenmesini frame/VSync zamanına göre
  // yeniden örnekler ve bu uyumsuzluğu giderir. Diğer platformlardaki
  // (Android S-Pen dahil) ve diğer Windows cihazlarındaki (örn. Asus Duo)
  // mevcut davranışı etkilememesi için yalnızca Windows'ta açılır.
  if (Platform.isWindows) {
    GestureBinding.instance.resamplingEnabled = true;
  }

  try {
    await dotenv.load(fileName: ".env");
  } catch (e) {
    debugPrint("dotenv yüklenemedi: $e");
  }

  runApp(const ProviderScope(child: InkFlowApp()));
}

class InkFlowApp extends ConsumerStatefulWidget {
  const InkFlowApp({super.key});

  @override
  ConsumerState<InkFlowApp> createState() => _InkFlowAppState();
}

class _InkFlowAppState extends ConsumerState<InkFlowApp> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  DateTime? _lastSPenEventTime;
  StreamSubscription? _intentSubscription;

  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid || Platform.isIOS) {
      _initQuickActions();
    }

    if (Platform.isAndroid) {
      _initSPenListener();
      _checkInitialSPenLaunch();
      _initReceiveSharingIntent();
    }

    if (Platform.isAndroid || Platform.isWindows) {
      ReminderService.instance.init(onTapNote: _handleReminderTap);
    }
  }

  /// Bir hatırlatma bildirimine dokunulduğunda (uygulama açıkken veya
  /// bildirimle soğuk başlatıldığında) ilgili nota döner.
  Future<void> _handleReminderTap(String noteId) async {
    final notes = ref.read(notesProvider);
    model.InknoteModel? note = notes.where((n) => n.id == noteId).firstOrNull;
    note ??= await ref.read(noteRepositoryProvider).getNote(noteId);
    if (note == null || !mounted) return;
    ref.read(activeNoteProvider.notifier).setNote(note);
    _navigatorKey.currentState?.push(
      MaterialPageRoute(builder: (_) => CanvasScreen(note: note!)),
    );
  }

  @override
  void dispose() {
    _intentSubscription?.cancel();
    super.dispose();
  }

  void _initReceiveSharingIntent() {
    // Uygulama bellekte çalışırken gelen paylaşımlar
    _intentSubscription = ReceiveSharingIntent.instance.getMediaStream().listen(
      (List<SharedMediaFile> value) {
        _handleSharedFiles(value);
      },
      onError: (err) {
        print("getMediaStream error: $err");
      },
    );

    // Uygulama kapalıyken gelen paylaşımlar
    ReceiveSharingIntent.instance.getInitialMedia().then((
      List<SharedMediaFile> value,
    ) {
      _handleSharedFiles(value);
    });
  }

  void _handleSharedFiles(List<SharedMediaFile> files) async {
    if (files.isEmpty) return;

    final pdfFile = files.firstWhere(
      (f) =>
          f.path.toLowerCase().endsWith('.pdf') ||
          f.mimeType == 'application/pdf',
      orElse: () => files.first,
    );

    if (pdfFile.path.toLowerCase().endsWith('.pdf') ||
        pdfFile.mimeType == 'application/pdf') {
      final String noteId = DateTime.now().millisecondsSinceEpoch.toString();
      final String sourcePath = pdfFile.path;
      final String savedPath = await copyFileToAppStorage(sourcePath, noteId);
      final fileName = p.basename(sourcePath);

      final newNote = model.InknoteModel(
        id: noteId,
        title: fileName.isNotEmpty ? fileName : 'Shared PDF',
        pageCount: 1, // CanvasScreen içinde pdf yüklenince güncellenir
        strokes: [],
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
        pdfPath: savedPath,
      );

      ref.read(activeNoteProvider.notifier).setNote(newNote);
      ref.read(notesProvider.notifier).addNote(newNote);

      _navigatorKey.currentState?.push(
        MaterialPageRoute(builder: (_) => CanvasScreen(note: newNote)),
      );
    }
  }

  void _initSPenListener() {
    spenChannel.setMethodCallHandler((call) async {
      spenEvents.add(call.method);
      if (call.method == 'onSPenDetached') {
        final now = DateTime.now();
        if (_lastSPenEventTime == null ||
            now.difference(_lastSPenEventTime!).inSeconds > 1) {
          _lastSPenEventTime = now;
          _navigatorKey.currentState?.push(
            MaterialPageRoute(builder: (context) => const QuickMemoScreen()),
          );
        }
      } else if (call.method == 'onSPenDocked') {
        // Broadcasted to spenEvents, QuickMemoScreen will handle it
      }
    });
  }

  Future<void> _checkInitialSPenLaunch() async {
    try {
      final bool? isSPenLaunch = await spenChannel.invokeMethod<bool>(
        'getInitialSPenIntent',
      );
      if (isSPenLaunch == true) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _navigatorKey.currentState?.push(
            MaterialPageRoute(builder: (_) => const QuickMemoScreen()),
          );
        });
      }
    } catch (_) {
      // Ignore
    }
  }

  void _initQuickActions() {
    const QuickActions quickActions = QuickActions();

    quickActions.initialize((String shortcutType) {
      if (shortcutType == 'action_quick_memo') {
        _navigatorKey.currentState?.pushReplacement(
          MaterialPageRoute(builder: (context) => const QuickMemoScreen()),
        );
      }
    });

    quickActions.setShortcutItems(<ShortcutItem>[
      const ShortcutItem(
        type: 'action_quick_memo',
        localizedTitle: 'Quick Memo',
        icon: 'ic_launcher',
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'InkFlow',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.deepPurple,
          brightness: Brightness.light,
        ),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.deepPurple,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      themeMode: ref.watch(settingsProvider).themeMode,
      navigatorKey: _navigatorKey,
      home: const HomeScreen(),
      debugShowCheckedModeBanner: false,
    );
  }
}

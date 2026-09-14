import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'data/models/note_model.dart';
import 'ui/screens/home_screen.dart';
import 'ui/screens/quick_memo_screen.dart';
import 'package:quick_actions/quick_actions.dart';
import 'providers/settings_provider.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  
  await Hive.initFlutter();
  
  // Register adapters (guarded to prevent double registration on hot restart)
  if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(NoteAdapter());
  if (!Hive.isAdapterRegistered(1)) Hive.registerAdapter(StrokeDataAdapter());
  if (!Hive.isAdapterRegistered(2)) Hive.registerAdapter(OffsetDataAdapter());
  if (!Hive.isAdapterRegistered(3)) Hive.registerAdapter(TextDataAdapter());
  
  runApp(
    const ProviderScope(
      child: InkFlowApp(),
    ),
  );
}

class InkFlowApp extends ConsumerStatefulWidget {
  const InkFlowApp({super.key});

  @override
  ConsumerState<InkFlowApp> createState() => _InkFlowAppState();
}

class _InkFlowAppState extends ConsumerState<InkFlowApp> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  static const MethodChannel _spenChannel = MethodChannel('inkflow/spen_events');
  DateTime? _lastSPenEventTime;

  @override
  void initState() {
    super.initState();
    _initQuickActions();
    _initSPenListener();
    // Uygulama tamamen kapalıyken S Pen ile açıldıysa,
    // Flutter engine hazır olduğunda bu sorgu ile öğrenilir.
    _checkInitialSPenLaunch();
  }

  void _initSPenListener() {
    // Bu path uygulama zaten çalışıyorken S Pen çıkarıldığında tetiklenir
    // (onNewIntent → invokeMethod("onSPenDetached")).
    _spenChannel.setMethodCallHandler((call) async {
      if (call.method == 'onSPenDetached') {
        final now = DateTime.now();
        // 1 saniye debounce — çift tetiklenmeyi önler
        if (_lastSPenEventTime == null ||
            now.difference(_lastSPenEventTime!).inSeconds > 1) {
          _lastSPenEventTime = now;
          _navigatorKey.currentState?.push(
            MaterialPageRoute(builder: (context) => const QuickMemoScreen()),
          );
        }
      } else if (call.method == 'onSPenDocked') {
        // Native side will close the app shortly.
        // Notes are auto-saved on every stroke, so nothing more is needed here.
      }
    });
  }

  /// Uygulama tamamen kapalıyken S Pen ile başlatıldıysa bunu tespit eder.
  /// Kotlin, Intent extra'yı [pendingSPenLaunch] flag'i olarak saklar;
  /// biz de Flutter hazır olunca bu flag'i sorgularız.
  Future<void> _checkInitialSPenLaunch() async {
    try {
      final bool? isSPenLaunch =
          await _spenChannel.invokeMethod<bool>('getInitialSPenIntent');
      if (isSPenLaunch == true) {
        // Navigator bir sonraki frame'de hazır olacak
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _navigatorKey.currentState?.push(
            MaterialPageRoute(builder: (_) => const QuickMemoScreen()),
          );
        });
      }
    } catch (_) {
      // Kotlin tarafı bulunamazsa (ör. test ortamı) sessizce geç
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
        icon: 'ic_launcher', // Usually the app icon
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

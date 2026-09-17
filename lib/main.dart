import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'ui/screens/home_screen.dart';
import 'ui/screens/quick_memo_screen.dart';
import 'package:quick_actions/quick_actions.dart';
import 'providers/settings_provider.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'dart:async';

const MethodChannel spenChannel = MethodChannel('inkflow/spen_events');
final StreamController<String> spenEvents = StreamController<String>.broadcast();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await dotenv.load(fileName: ".env");
  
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
  DateTime? _lastSPenEventTime;

  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid || Platform.isIOS) {
      _initQuickActions();
    }
    
    if (Platform.isAndroid) {
      _initSPenListener();
      _checkInitialSPenLaunch();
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
      final bool? isSPenLaunch =
          await spenChannel.invokeMethod<bool>('getInitialSPenIntent');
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

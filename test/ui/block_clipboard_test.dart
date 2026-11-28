import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflow/data/models/inknote_model.dart';
import 'package:inkflow/providers/note_providers.dart';
import 'package:inkflow/providers/suggestion_provider.dart';
import 'package:inkflow/services/suggestion/suggestion_service.dart';
import 'package:inkflow/ui/widgets/canvas_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Diskten/Drive'dan bağımsız not listesi — bkz. checklist_backspace_test.dart.
class _FakeNotes extends NotesNotifier {
  _FakeNotes(this._initial);

  final List<InknoteModel> _initial;

  @override
  List<InknoteModel> build() => _initial;

  @override
  Future<void> updateNote(InknoteModel note) async {
    state = [
      for (final n in state)
        if (n.id == note.id) note else n,
    ];
  }
}

Future<void> _pressCtrl(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
  await tester.sendKeyEvent(key);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
  // _cutSelectedBlocks/_copySelectedBlocks await Clipboard.setData before
  // mutating state; a few extra pumps let that microtask gap resolve
  // (pumpAndSettle alone does not guarantee it since no new frame is
  // scheduled while the Future is pending).
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    final docs = Directory.systemTemp.createTempSync('inkflow_canvas').path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => docs,
        );
    // CanvasClipboard.copyPayload awaits Clipboard.setData (SystemChannels.
    // platform); without a mock handler this never resolves in widget tests.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          return null;
        });
  });

  testWidgets(
    'Ctrl+A ile tümünü seçip Ctrl+X ile kesmek bloğu kaldırır; Ctrl+V ile '
    'geri yapıştırmak metni (yeni bir id ile) sayfaya döndürür.',
    (tester) async {
      tester.view.physicalSize = const Size(900, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final note = InknoteModel(
        id: 'n1',
        createdAt: DateTime(2026, 11, 8),
        updatedAt: DateTime(2026, 11, 8),
        texts: [
          TextData(
            id: 't1',
            text: 'Kesilecek metin',
            x: 0,
            y: 50,
            colorValue: 0xFF000000,
            fontSize: 12.0,
          ),
        ],
      );

      final container = ProviderContainer(
        overrides: [
          notesProvider.overrideWith(() => _FakeNotes([note])),
          suggestionServiceProvider.overrideWith((ref) => SuggestionService()),
        ],
      );
      addTearDown(container.dispose);
      container.read(activeNoteProvider.notifier).setNote(note);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: CanvasWidget())),
        ),
      );
      await tester.pump();

      expect(find.textContaining('Kesilecek metin'), findsOneWidget);

      await _pressCtrl(tester, LogicalKeyboardKey.keyA);
      await _pressCtrl(tester, LogicalKeyboardKey.keyX);

      expect(find.textContaining('Kesilecek metin'), findsNothing);
      expect(container.read(activeNoteProvider)!.texts, isEmpty);

      await _pressCtrl(tester, LogicalKeyboardKey.keyV);

      expect(find.textContaining('Kesilecek metin'), findsOneWidget);
      final activeAfterPaste = container.read(activeNoteProvider)!;
      expect(activeAfterPaste.texts, hasLength(1));
      expect(activeAfterPaste.texts.single.id, isNot('t1'));
      expect(activeAfterPaste.texts.single.text, 'Kesilecek metin');
    },
  );
}

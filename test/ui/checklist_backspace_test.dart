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

/// Diskten ve Drive'dan bağımsız not listesi: güncellemeler yalnızca bellekte
/// tutulur, zamanlanmış kayıt/senkron zamanlayıcısı oluşturmaz.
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
  });

  testWidgets(
    'imleç bir checklist bloğunun başındayken Backspace bloğun başına kadar siler',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final note = InknoteModel(
        id: 'n1',
        createdAt: DateTime(2026, 10, 5),
        updatedAt: DateTime(2026, 10, 5),
        checklists: [
          ChecklistData(
            id: 'c1',
            x: 0,
            y: 100,
            rows: [
              ChecklistRow(id: 'r1', text: 'A'),
              ChecklistRow(id: 'r2', text: ''),
              ChecklistRow(id: 'r3', text: ''),
              ChecklistRow(id: 'r4', text: 'B'),
            ],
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

      // Son satırdaki "B"ye dokun: düzenleme başlar, imleç satır sonuna gelir.
      await tester.tap(find.text('B'));
      await tester.pump();
      await tester.pump();

      EditableText editor() =>
          tester.widget<EditableText>(find.byType(EditableText).first);
      List<String> rowTexts() => [
        for (final r
            in container.read(activeNoteProvider)!.checklists.first.rows)
          r.text,
      ];

      expect(find.byType(EditableText), findsOneWidget);
      expect(editor().controller.text, 'A\n\n\nB');

      // İmleci "B"nin başına al.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(editor().controller.selection.baseOffset, 4);

      // Art arda Backspace: her basışta bir önceki satıra birleşmeli.
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pump();
      expect(editor().controller.text, 'A\n\nB');
      expect(rowTexts(), ['A', '', 'B']);

      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pump();
      expect(editor().controller.text, 'A\nB');
      expect(rowTexts(), ['A', 'B']);

      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pump();
      expect(editor().controller.text, 'AB');
      expect(rowTexts(), ['AB']);

      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pump();
      expect(editor().controller.text, 'B');
      expect(rowTexts(), ['B']);

      // Blok başına gelindi: daha fazla silinecek satır yok, metin korunur.
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pump();
      expect(editor().controller.text, 'B');
      expect(rowTexts(), ['B']);
    },
  );
}

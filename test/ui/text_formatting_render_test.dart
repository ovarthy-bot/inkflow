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

  testWidgets('isItalic=true bir TextData italik render edilir', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final note = InknoteModel(
      id: 'n1',
      createdAt: DateTime(2026, 10, 8),
      updatedAt: DateTime(2026, 10, 8),
      texts: [
        TextData(
          id: 't1',
          text: 'italik metin',
          x: 0,
          y: 100,
          colorValue: 0xFF000000,
          fontSize: 12.0,
          isItalic: true,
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

    final richText = tester
        .widgetList<RichText>(find.byType(RichText))
        .where((w) => w.text.toPlainText().contains('italik metin'));
    expect(richText, isNotEmpty);

    // _buildColoredTextSpans iç içe TextSpan'lar üretir (renkli alt aralıklar
    // için); gerçek metni taşıyan YAPRAK span'ı özyinelemeli arıyoruz.
    TextSpan? findLeafWithText(InlineSpan span, String needle) {
      if (span is TextSpan) {
        if (span.text?.contains(needle) ?? false) return span;
        for (final child in span.children ?? const <InlineSpan>[]) {
          final found = findLeafWithText(child, needle);
          if (found != null) return found;
        }
      }
      return null;
    }

    final leaf = findLeafWithText(richText.first.text, 'italik metin');
    expect(
      leaf,
      isNotNull,
      reason: 'italik metni taşıyan yaprak span bulunamadı',
    );
    expect(leaf!.style?.fontStyle, FontStyle.italic);
  });

  testWidgets(
    'isBulletList=true bir ChecklistData checkbox yerine madde noktası gösterir',
    (tester) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final note = InknoteModel(
        id: 'n1',
        createdAt: DateTime(2026, 10, 8),
        updatedAt: DateTime(2026, 10, 8),
        checklists: [
          ChecklistData(
            id: 'c1',
            x: 0,
            y: 100,
            isBulletList: true,
            rows: [ChecklistRow(id: 'r1', text: 'madde 1')],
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

      expect(find.byType(Checkbox), findsNothing);
      expect(find.text('madde 1'), findsOneWidget);
    },
  );
}

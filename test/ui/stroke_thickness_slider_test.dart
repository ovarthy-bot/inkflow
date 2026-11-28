import 'dart:io';
import 'package:flutter/gestures.dart';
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

  testWidgets(
    'kalem kalınlığı popup menüsündeki Slider sürüklenince, sonraki çizilen '
    'stroke o ondalıklı kalınlıkla kaydedilir (eski 3 sabit kademeli '
    'showMenu yerine)',
    (tester) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final note = InknoteModel(
        id: 'n1',
        createdAt: DateTime(2026, 10, 8),
        updatedAt: DateTime(2026, 10, 8),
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

      // Kalem aracı varsayılan olarak zaten örtük aktif (bkz. _isPenMode):
      // "El Yazısı" düğmesine basmak doğrudan kalınlık menüsünü açar.
      await tester.tap(find.byIcon(Icons.draw));
      await tester.pumpAndSettle();

      final sliderFinder = find.byType(Slider);
      expect(sliderFinder, findsOneWidget);
      final sliderBefore = tester.widget<Slider>(sliderFinder);
      // 0.5-20.0 aralığı, 0.5 adım => 39 bölüm (eski 3 sabit kademe değil).
      expect(sliderBefore.min, 0.5);
      expect(sliderBefore.max, 20.0);
      expect(sliderBefore.divisions, 39);

      // Slider'ı sürükleyerek daha kalın bir değere taşı.
      await tester.drag(sliderFinder, const Offset(150, 0));
      await tester.pump();

      // Menüyü dışarı dokunarak kapat.
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Tuvale stylus ile bir stroke çiz.
      final gesture = await tester.startGesture(
        const Offset(200, 300),
        kind: PointerDeviceKind.stylus,
      );
      await gesture.moveTo(const Offset(260, 340));
      await gesture.up();
      await tester.pump();

      final current = container.read(activeNoteProvider);
      expect(current, isNotNull);
      expect(current!.strokes, isNotEmpty);
      final width = current.strokes.last.strokeWidth;
      // Varsayılan 3.5'ten belirgin biçimde farklı ve slider aralığı içinde.
      expect(width, isNot(closeTo(3.5, 0.2)));
      expect(width, greaterThanOrEqualTo(0.5));
      expect(width, lessThanOrEqualTo(20.0));
    },
  );
}

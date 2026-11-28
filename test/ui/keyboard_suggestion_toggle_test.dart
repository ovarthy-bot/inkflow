import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflow/data/models/inknote_model.dart';
import 'package:inkflow/providers/note_providers.dart';
import 'package:inkflow/providers/settings_provider.dart';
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

/// Gerçek _loadSettings()'in (async, SharedPreferences'tan okur) tetiklediği
/// yarış durumunu önlemek için sabit bir AppSettings döner — bkz.
/// shift_word_suggestion_test.dart'taki aynı desen.
class _FixedSettings extends SettingsNotifier {
  _FixedSettings({required this.vardiyaRaporuEnabled});

  final bool vardiyaRaporuEnabled;

  @override
  AppSettings build() =>
      AppSettings(isVardiyaRaporuEnabled: vardiyaRaporuEnabled);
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

  InknoteModel makeNoteWithEmptyText() => InknoteModel(
    id: 'n1',
    createdAt: DateTime(2026, 11, 8),
    updatedAt: DateTime(2026, 11, 8),
    texts: [
      TextData(
        id: 't1',
        text: 'x',
        x: 0,
        y: 100,
        colorValue: 0xFF000000,
        fontSize: 12.0,
      ),
    ],
  );

  Future<void> pumpNote(
    WidgetTester tester,
    InknoteModel note, {
    required bool vardiyaRaporuEnabled,
  }) async {
    tester.view.physicalSize = const Size(900, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = ProviderContainer(
      overrides: [
        notesProvider.overrideWith(() => _FakeNotes([note])),
        suggestionServiceProvider.overrideWith((ref) => SuggestionService()),
        settingsProvider.overrideWith(
          () => _FixedSettings(vardiyaRaporuEnabled: vardiyaRaporuEnabled),
        ),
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
  }

  Future<void> enterEditMode(WidgetTester tester) async {
    final tapPoint = tester.getTopLeft(find.text('x')) + const Offset(4, 4);
    await tester.tapAt(tapPoint);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tapAt(tapPoint);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'VARDİYA RAPORU aktifken ana metin kutusunun klavye kelime önerisi '
    'gösterilir',
    (tester) async {
      await pumpNote(
        tester,
        makeNoteWithEmptyText(),
        vardiyaRaporuEnabled: true,
      );
      await enterEditMode(tester);

      final field = tester.widget<TextField>(find.byType(TextField).first);
      expect(field.enableSuggestions, isTrue);
    },
  );

  testWidgets(
    'VARDİYA RAPORU pasifken ana metin kutusunun klavye kelime önerisi '
    'kapalı kalır',
    (tester) async {
      await pumpNote(
        tester,
        makeNoteWithEmptyText(),
        vardiyaRaporuEnabled: false,
      );
      await enterEditMode(tester);

      final field = tester.widget<TextField>(find.byType(TextField).first);
      expect(field.enableSuggestions, isFalse);
    },
  );
}

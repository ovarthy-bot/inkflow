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
/// yarış durumunu önlemek için sabit bir AppSettings döner.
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

  tearDown(() {
    CanvasWidget.debugForceMobileControls = null;
  });

  InknoteModel makeNote() => InknoteModel(
    id: 'n1',
    createdAt: DateTime(2026, 11, 27),
    updatedAt: DateTime(2026, 11, 27),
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

  Future<ProviderContainer> pumpNote(
    WidgetTester tester, {
    required bool vardiyaRaporuEnabled,
    bool keyboardVisible = false,
  }) async {
    tester.view.physicalSize = const Size(900, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final note = makeNote();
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
        child: MaterialApp(
          home: Scaffold(
            // Klavye açıkken viewInsets.bottom > 0 olur; widget bu değere
            // bakarak köşe düğmesini gizler.
            body: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  viewInsets: keyboardVisible
                      ? const EdgeInsets.only(bottom: 300)
                      : EdgeInsets.zero,
                ),
                child: const CanvasWidget(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return container;
  }

  testWidgets('mobilde köşedeki VARDİYA RAPORU düğmesi modu açar', (
    tester,
  ) async {
    CanvasWidget.debugForceMobileControls = true;
    final container = await pumpNote(tester, vardiyaRaporuEnabled: false);

    final button = find.byTooltip('VARDİYA RAPORU modu');
    expect(button, findsOneWidget);

    await tester.tap(button);
    await tester.pumpAndSettle();

    expect(container.read(settingsProvider).isVardiyaRaporuEnabled, isTrue);
    expect(find.byTooltip('VARDİYA RAPORU modu açık'), findsOneWidget);
  });

  testWidgets('mod açıkken düğmeye basmak modu kapatır', (tester) async {
    CanvasWidget.debugForceMobileControls = true;
    final container = await pumpNote(tester, vardiyaRaporuEnabled: true);

    await tester.tap(find.byTooltip('VARDİYA RAPORU modu açık'));
    await tester.pumpAndSettle();

    expect(container.read(settingsProvider).isVardiyaRaporuEnabled, isFalse);
  });

  testWidgets('masaüstünde köşe düğmesi gösterilmez', (tester) async {
    CanvasWidget.debugForceMobileControls = false;
    await pumpNote(tester, vardiyaRaporuEnabled: false);

    expect(find.byTooltip('VARDİYA RAPORU modu'), findsNothing);
    expect(find.byTooltip('VARDİYA RAPORU modu açık'), findsNothing);
  });

  testWidgets('klavye açıkken köşe düğmesi gizlenir', (tester) async {
    CanvasWidget.debugForceMobileControls = true;
    await pumpNote(tester, vardiyaRaporuEnabled: false, keyboardVisible: true);

    expect(find.byTooltip('VARDİYA RAPORU modu'), findsNothing);
  });
}

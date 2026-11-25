import 'dart:io';
import 'package:flutter/material.dart';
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
    state = [for (final n in state) if (n.id == note.id) note else n];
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
    'canvasReadOnlyProvider true iken bir metin kutusuna iki kez dokunmak '
    'düzenlemeyi AÇMAZ; false\'a dönünce aynı kutu normal şekilde '
    'düzenlenebilir ve mevcut metin kaybolmaz.',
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
            text: 'Merhaba dünya',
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
      container.read(canvasReadOnlyProvider.notifier).toggle();

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: CanvasWidget())),
        ),
      );
      await tester.pump();

      final tapPoint = tester.getTopLeft(find.textContaining('Merhaba')) +
          const Offset(20, 10);
      await tester.tapAt(tapPoint);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tapAt(tapPoint);
      await tester.pumpAndSettle();

      // Okuma modunda hiçbir metin kutusu EditableText'e dönüşmemeli.
      expect(find.byType(EditableText), findsNothing);
      expect(find.textContaining('Merhaba'), findsOneWidget);

      // Düzenlemeye geç: aynı kutu artık normal şekilde açılabilmeli ve
      // metin olduğu gibi korunmalı.
      container.read(canvasReadOnlyProvider.notifier).toggle();
      await tester.pump();
      await tester.tapAt(tapPoint);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tapAt(tapPoint);
      await tester.pumpAndSettle();

      expect(find.byType(EditableText), findsWidgets);
      final editor = tester.widget<EditableText>(
        find.byType(EditableText).first,
      );
      expect(editor.controller.text, 'Merhaba dünya');
    },
  );

  testWidgets(
    'Bir metin kutusu aktif düzenlenirken okuma moduna geçmek açık '
    'oturumu hemen kapatır (klavye/EditableText kaybolur) ve metni korur; '
    'yazmaya devam edilemez.',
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
            text: 'Merhaba dünya',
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

      final tapPoint = tester.getTopLeft(find.textContaining('Merhaba')) +
          const Offset(20, 10);
      await tester.tapAt(tapPoint);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tapAt(tapPoint);
      await tester.pumpAndSettle();

      expect(find.byType(EditableText), findsWidgets);

      // Hâlâ düzenleme açıkken (gerçek kullanımda: klavye hâlâ ekranda,
      // kullanıcı yazmaya devam ediyor) okuma moduna geçiliyor.
      container.read(canvasReadOnlyProvider.notifier).toggle();
      await tester.pumpAndSettle();

      // Açık oturum hemen kapanmalı: artık hiçbir EditableText kalmamalı.
      expect(find.byType(EditableText), findsNothing);
      // Metin, oturum kapanırken kaydedilen hâliyle sayfada kalmalı.
      expect(find.textContaining('Merhaba'), findsOneWidget);
      expect(container.read(activeNoteProvider)!.texts.single.text,
          'Merhaba dünya');
    },
  );
}

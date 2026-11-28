import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflow/data/models/inknote_model.dart';
import 'package:inkflow/providers/note_providers.dart';
import 'package:inkflow/ui/widgets/canvas_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
    final docs = Directory.systemTemp.createTempSync('inkflow_page_swipe').path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => docs,
        );
  });

  tearDown(() {
    CanvasWidget.debugForceAndroidPageSwipe = null;
  });

  InknoteModel makeMultiPageNote({int pageCount = 3}) => InknoteModel(
    id: 'n1',
    createdAt: DateTime(2026, 11, 28),
    updatedAt: DateTime(2026, 11, 28),
    pageCount: pageCount,
    texts: [
      TextData(
        id: 't1',
        text: 'Sayfa 1 metni',
        x: 20,
        y: 100,
        colorValue: 0xFF000000,
        fontSize: 12.0,
      ),
    ],
  );

  Future<void> pumpNote(
    WidgetTester tester,
    InknoteModel note, {
    required bool androidSwipeEnabled,
  }) async {
    CanvasWidget.debugForceAndroidPageSwipe = androidSwipeEnabled;
    tester.view.physicalSize = const Size(412, 850);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = ProviderContainer(
      overrides: [
        notesProvider.overrideWith(() => _FakeNotes([note])),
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
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Android yatay sayfa kaydırma aktifken sola kaydırmak sıradaki sayfaya, '
    'sağa kaydırmak önceki sayfaya geçirir',
    (tester) async {
      await pumpNote(tester, makeMultiPageNote(pageCount: 3), androidSwipeEnabled: true);

      expect(find.text('1 / 3'), findsOneWidget);

      // Sola kaydır -> Sayfa 2 (2 / 3)
      await tester.timedDragFrom(
        const Offset(320, 400),
        const Offset(-220, 0),
        const Duration(milliseconds: 150),
        pointer: 1,
      );
      await tester.pumpAndSettle();

      expect(find.text('2 / 3'), findsOneWidget);

      // Tekrar sola kaydır -> Sayfa 3 (3 / 3)
      await tester.timedDragFrom(
        const Offset(320, 400),
        const Offset(-220, 0),
        const Duration(milliseconds: 150),
        pointer: 2,
      );
      await tester.pumpAndSettle();

      expect(find.text('3 / 3'), findsOneWidget);

      // Sağa kaydır -> Sayfa 2 (2 / 3)
      await tester.timedDragFrom(
        const Offset(100, 400),
        const Offset(220, 0),
        const Duration(milliseconds: 150),
        pointer: 3,
      );
      await tester.pumpAndSettle();

      expect(find.text('2 / 3'), findsOneWidget);
    },
  );

  testWidgets(
    'Android dışı platformlarda yatay kaydırma sayfa değiştirmez',
    (tester) async {
      await pumpNote(tester, makeMultiPageNote(pageCount: 3), androidSwipeEnabled: false);

      expect(find.text('1 / 3'), findsOneWidget);

      await tester.timedDragFrom(
        const Offset(320, 400),
        const Offset(-220, 0),
        const Duration(milliseconds: 150),
        pointer: 1,
      );
      await tester.pumpAndSettle();

      expect(find.text('1 / 3'), findsOneWidget);
    },
  );
}

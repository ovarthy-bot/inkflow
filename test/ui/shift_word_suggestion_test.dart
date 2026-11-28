import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflow/data/models/inknote_model.dart';
import 'package:inkflow/providers/note_providers.dart';
import 'package:inkflow/providers/settings_provider.dart';
import 'package:inkflow/providers/shift_successor_provider.dart';
import 'package:inkflow/providers/suggestion_provider.dart';
import 'package:inkflow/services/suggestion/shift_successor_service.dart';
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

/// Testin kendi AppSettings'ini döner; gerçek _loadSettings()'in (async,
/// SharedPreferences'tan okur) tetiklediği yarış durumunu baştan önler —
/// bkz. SettingsNotifier.build() yorumu.
class _FixedSettings extends SettingsNotifier {
  _FixedSettings({required this.enabled});

  final bool enabled;

  @override
  AppSettings build() => AppSettings(isVardiyaRaporuEnabled: enabled);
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

  ShiftSuccessorService fakeSuccessorService() {
    return ShiftSuccessorService()..loadFromJson(
      jsonEncode({
        'TAKILDI': [
          {'next': 'VE', 'count': 5},
          {'next': 'SEALANT', 'count': 2},
          {'next': 'B/C', 'count': 1},
        ],
      }),
    );
  }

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

  Future<ProviderContainer> pumpNote(
    WidgetTester tester,
    InknoteModel note, {
    required bool autocompleteEnabled,
  }) async {
    tester.view.physicalSize = const Size(900, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = ProviderContainer(
      overrides: [
        notesProvider.overrideWith(() => _FakeNotes([note])),
        suggestionServiceProvider.overrideWith((ref) => SuggestionService()),
        shiftSuccessorServiceProvider.overrideWithValue(fakeSuccessorService()),
        settingsProvider.overrideWith(
          // VARDİYA RAPORU modu açıkken uygulama içi öneri çubuğu kapalıdır;
          // bu yüzden "autocompleteEnabled" bayrağı ters çevrilerek verilir.
          () => _FixedSettings(enabled: !autocompleteEnabled),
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
    return container;
  }

  Future<void> enterEditMode(WidgetTester tester) async {
    final tapPoint = tester.getTopLeft(find.text('x')) + const Offset(4, 4);
    await tester.tapAt(tapPoint);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tapAt(tapPoint);
    await tester.pumpAndSettle();
  }

  testWidgets('bayrak kapalıyken tamamlanmış bir kelime yazınca öneri '
      'çıkmaz', (tester) async {
    await pumpNote(tester, makeNoteWithEmptyText(), autocompleteEnabled: false);
    await enterEditMode(tester);

    await tester.enterText(find.byType(TextField).first, 'TAKILDI');
    await tester.pump();

    expect(find.text('VE'), findsNothing);
  });

  testWidgets('bayrak açıkken tamamlanmış bir kelimeden sonra en sık '
      'geçen ardıl kelimeler önerilir', (tester) async {
    await pumpNote(tester, makeNoteWithEmptyText(), autocompleteEnabled: true);
    await enterEditMode(tester);

    await tester.enterText(find.byType(TextField).first, 'TAKILDI');
    await tester.pump();

    expect(find.text('VE'), findsOneWidget);
    expect(find.text('SEALANT'), findsOneWidget);
  });

  testWidgets('küçük harfle yazılan tamamlanmış kelime de aynı önerileri '
      'getirir', (tester) async {
    await pumpNote(tester, makeNoteWithEmptyText(), autocompleteEnabled: true);
    await enterEditMode(tester);

    await tester.enterText(find.byType(TextField).first, 'takıldı');
    await tester.pump();

    expect(find.text('VE'), findsOneWidget);
  });

  testWidgets('sözlükte olmayan bir token için öneri gösterilmez', (
    tester,
  ) async {
    await pumpNote(tester, makeNoteWithEmptyText(), autocompleteEnabled: true);
    await enterEditMode(tester);

    await tester.enterText(find.byType(TextField).first, 'xyz123');
    await tester.pump();

    expect(find.text('VE'), findsNothing);
  });

  testWidgets('imleç metnin ortasına taşınınca öneri kaybolur', (tester) async {
    await pumpNote(tester, makeNoteWithEmptyText(), autocompleteEnabled: true);
    await enterEditMode(tester);

    await tester.enterText(find.byType(TextField).first, 'TAKILDI ARKA');
    await tester.pump();
    expect(find.text('VE'), findsNothing); // "ARKA" sözlükte yok.

    final editor = tester.widget<EditableText>(find.byType(EditableText).first);
    editor.controller.selection = const TextSelection.collapsed(offset: 3);
    await tester.pump();

    expect(find.text('VE'), findsNothing);
  });

  testWidgets('Tab ile kabul edilince kelime tek boşlukla metne eklenir', (
    tester,
  ) async {
    final container = await pumpNote(
      tester,
      makeNoteWithEmptyText(),
      autocompleteEnabled: true,
    );
    await enterEditMode(tester);

    await tester.enterText(find.byType(TextField).first, 'TAKILDI');
    await tester.pump();
    expect(find.text('VE'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();

    final editor = tester.widget<EditableText>(find.byType(EditableText).first);
    expect(editor.controller.text, 'TAKILDI VE');
    expect(container.read(activeNoteProvider)!.texts.single.text, 'TAKILDI VE');
  });

  testWidgets('ArrowRight ile ikinci öneriye geçip Tab ile kabul etmek '
      'ikinci kelimeyi ekler', (tester) async {
    await pumpNote(tester, makeNoteWithEmptyText(), autocompleteEnabled: true);
    await enterEditMode(tester);

    await tester.enterText(find.byType(TextField).first, 'TAKILDI');
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();

    final editor = tester.widget<EditableText>(find.byType(EditableText).first);
    expect(editor.controller.text, 'TAKILDI SEALANT');
  });

  testWidgets(
    'Enter öneriyi KABUL ETMEZ — çubuk açıkken bile normal yeni satır '
    'davranışına düşer (not yazarken istenmeyen kelime eklenmesini önler)',
    (tester) async {
      await pumpNote(
        tester,
        makeNoteWithEmptyText(),
        autocompleteEnabled: true,
      );
      await enterEditMode(tester);

      await tester.enterText(find.byType(TextField).first, 'TAKILDI');
      await tester.pump();
      expect(find.text('VE'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      // Test ortamında ham Enter tuşunun EditableText'e satır sonu olarak
      // ulaşıp ulaşmaması platforma/klavye kısayolu yapılandırmasına bağlı
      // olabilir; burada asıl doğrulanan şey, bizim dinleyicimizin Enter'ı
      // YAKALAYIP öneriyi KABUL ETMEDİĞİ — metin kesinlikle "TAKILDI VE"
      // olmamalı.
      final editor = tester.widget<EditableText>(
        find.byType(EditableText).first,
      );
      expect(editor.controller.text, isNot(contains('VE')));
      expect(editor.controller.text, startsWith('TAKILDI'));
    },
  );

  testWidgets('Escape öneri çubuğunu kapatır ama yazılan metni korur', (
    tester,
  ) async {
    await pumpNote(tester, makeNoteWithEmptyText(), autocompleteEnabled: true);
    await enterEditMode(tester);

    await tester.enterText(find.byType(TextField).first, 'TAKILDI');
    await tester.pump();
    expect(find.text('VE'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();

    expect(find.text('VE'), findsNothing);
    final editor = tester.widget<EditableText>(find.byType(EditableText).first);
    expect(editor.controller.text, 'TAKILDI');
  });

  testWidgets('bir çipe dokunmak da öneriyi aynı şekilde ekler', (
    tester,
  ) async {
    await pumpNote(tester, makeNoteWithEmptyText(), autocompleteEnabled: true);
    await enterEditMode(tester);

    await tester.enterText(find.byType(TextField).first, 'TAKILDI');
    await tester.pump();

    await tester.tap(find.text('VE'));
    await tester.pump();

    final editor = tester.widget<EditableText>(find.byType(EditableText).first);
    expect(editor.controller.text, 'TAKILDI VE');
  });

  testWidgets(
    '"/" içeren ifadeler için tek harf yazılsa da ("B") öneri korunur ve '
    'seçildiğinde harfin yerine tamamlanır',
    (tester) async {
      await pumpNote(
        tester,
        makeNoteWithEmptyText(),
        autocompleteEnabled: true,
      );
      await enterEditMode(tester);

      await tester.enterText(find.byType(TextField).first, 'TAKILDI.\nB');
      await tester.pump();

      expect(find.text('B/C'), findsOneWidget);
      // Standart kelimeler ("VE", "SEALANT") "B" ile başlamadığı gibi tek harf
      // kuralına da tabidir.
      expect(find.text('VE'), findsNothing);

      await tester.tap(find.text('B/C'));
      await tester.pump();

      final editor = tester.widget<EditableText>(
        find.byType(EditableText).first,
      );
      expect(editor.controller.text, 'TAKILDI.\nB/C');
    },
  );

  testWidgets(
    'yarım kelime tamamlama da vardiya sözlüğünden ("SEA" -> "SEALANT") '
    'beslenir ve seçildiğinde kelimeyi tamamlar',
    (tester) async {
      await pumpNote(
        tester,
        makeNoteWithEmptyText(),
        autocompleteEnabled: true,
      );
      await enterEditMode(tester);

      await tester.enterText(find.byType(TextField).first, 'SEA');
      await tester.pump();

      expect(find.text('SEALANT'), findsOneWidget);

      await tester.tap(find.text('SEALANT'));
      await tester.pump();

      final editor = tester.widget<EditableText>(
        find.byType(EditableText).first,
      );
      expect(editor.controller.text, 'SEALANT');
    },
  );
}

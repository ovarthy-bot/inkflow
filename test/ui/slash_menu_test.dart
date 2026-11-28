import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflow/data/models/inknote_model.dart';
import 'package:inkflow/providers/canvas_history_provider.dart';
import 'package:inkflow/providers/note_providers.dart';
import 'package:inkflow/providers/suggestion_provider.dart';
import 'package:inkflow/services/suggestion/suggestion_service.dart';
import 'package:inkflow/ui/widgets/block_insert_menu.dart';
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

  Future<ProviderContainer> pumpNoteWithEmptyText(
    WidgetTester tester,
    InknoteModel note,
  ) async {
    tester.view.physicalSize = const Size(900, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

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
    return container;
  }

  // Metin "" değil 'x' ile başlar: metin kutuları checklist satırlarından
  // farklı olarak İKİ dokunuş ister (ilk dokunuş sadece seçer, ikincisi
  // düzenlemeyi başlatır — bkz. cursor_viewport_test.dart) ve boş bir
  // kutunun dokunulacak görünür içeriği olmaz. Düzenleme başladıktan sonra
  // `enterText` ile 'x' tamamen "/"yle değiştirilir.
  InknoteModel makeNoteWithEmptyText() => InknoteModel(
    id: 'n1',
    createdAt: DateTime(2026, 10, 25),
    updatedAt: DateTime(2026, 10, 25),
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

  Future<void> enterEditMode(WidgetTester tester) async {
    final tapPoint = tester.getTopLeft(find.text('x')) + const Offset(4, 4);
    await tester.tapAt(tapPoint);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tapAt(tapPoint);
    await tester.pumpAndSettle();
  }

  testWidgets('"/" yazınca blok menüsü açılır ve devamı filtreler', (
    tester,
  ) async {
    final note = makeNoteWithEmptyText();
    await pumpNoteWithEmptyText(tester, note);
    await enterEditMode(tester);

    expect(find.byType(BlockInsertMenu), findsNothing);

    await tester.enterText(find.byType(TextField).first, '/');
    await tester.pump();

    expect(find.byType(BlockInsertMenu), findsOneWidget);
    expect(find.text('Metin'), findsOneWidget);
    expect(find.text('Yapılacaklar listesi'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, '/yap');
    await tester.pump();

    expect(find.text('Yapılacaklar listesi'), findsOneWidget);
    expect(find.text('Metin'), findsNothing);
  });

  testWidgets('Escape menüyü kapatır ama yazılan "/filtre" metnini korur', (
    tester,
  ) async {
    final note = makeNoteWithEmptyText();
    await pumpNoteWithEmptyText(tester, note);
    await enterEditMode(tester);
    await tester.enterText(find.byType(TextField).first, '/xyz');
    await tester.pump();
    expect(find.byType(BlockInsertMenu), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();

    expect(find.byType(BlockInsertMenu), findsNothing);
    final editor = tester.widget<EditableText>(find.byType(EditableText).first);
    expect(editor.controller.text, '/xyz');
  });

  testWidgets(
    'Ok tuşlarıyla gezinip Enter ile seçmek metni checklist bloğuna çevirir '
    've TextField"a sızıp fazladan boş blok eklemez (bkz. web sürümündeki '
    'stopPropagation hatası)',
    (tester) async {
      final note = makeNoteWithEmptyText();
      final container = await pumpNoteWithEmptyText(tester, note);
      await enterEditMode(tester);
      await tester.enterText(find.byType(TextField).first, '/');
      await tester.pump();

      // Sıra: Metin(0), Başlık 1(1), Başlık 2(2), Başlık 3(3),
      // Madde işaretli liste(4), Numaralı liste(5), Yapılacaklar listesi(6).
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.byType(BlockInsertMenu), findsNothing);
      final activeNote = container.read(activeNoteProvider)!;
      expect(activeNote.texts, isEmpty);
      expect(activeNote.checklists, hasLength(1));
      expect(activeNote.checklists.first.isBulletList, isFalse);
      expect(activeNote.checklists.first.isNumberedList, isFalse);
    },
  );

  testWidgets('Fare ile "Numaralı liste" seçmek isNumberedList=true üretir', (
    tester,
  ) async {
    final note = makeNoteWithEmptyText();
    final container = await pumpNoteWithEmptyText(tester, note);
    await enterEditMode(tester);
    await tester.enterText(find.byType(TextField).first, '/numar');
    await tester.pump();

    expect(find.text('Numaralı liste'), findsOneWidget);
    await tester.tap(find.text('Numaralı liste'));
    await tester.pump();
    await tester.pumpAndSettle();

    final activeNote = container.read(activeNoteProvider)!;
    expect(activeNote.texts, isEmpty);
    expect(activeNote.checklists, hasLength(1));
    expect(activeNote.checklists.first.isNumberedList, isTrue);
    expect(activeNote.checklists.first.isBulletList, isFalse);
  });

  testWidgets(
    '"Başlık 1" seçmek aktif metnin fontSize\'ını geri alınabilir şekilde büyütür',
    (tester) async {
      final note = makeNoteWithEmptyText();
      final container = await pumpNoteWithEmptyText(tester, note);
      await enterEditMode(tester);
      // "h1" anahtar kelimesiyle yalnızca "Başlık 1" eşleşir (bkz.
      // _kSlashTriggerPattern: tetikleyici harf+rakam kabul eder, "1" rakamı
      // da dahil — aksi hâlde "h1" gibi filtreler hiç yazılamazdı).
      await tester.enterText(find.byType(TextField).first, '/h1');
      await tester.pump();

      expect(find.text('Başlık 1'), findsOneWidget);
      expect(find.text('Başlık 2'), findsNothing);
      await tester.tap(find.text('Başlık 1'));
      await tester.pump();

      var activeNote = container.read(activeNoteProvider)!;
      expect(activeNote.texts.first.fontSize, 20.0);
      expect(
        container.read(canvasHistoryProvider).canUndo,
        isTrue,
        reason:
            'Başlık değişikliği geri alınabilir olmalı (eski kodda bu eksikti).',
      );

      container.read(canvasHistoryProvider.notifier).undo();
      activeNote = container.read(activeNoteProvider)!;
      expect(activeNote.texts.first.fontSize, 12.0);
    },
  );

  testWidgets('"Alıntı" seçmek isQuote\'u geri alınabilir şekilde açar', (
    tester,
  ) async {
    final note = makeNoteWithEmptyText();
    final container = await pumpNoteWithEmptyText(tester, note);
    await enterEditMode(tester);
    await tester.enterText(find.byType(TextField).first, '/alinti');
    await tester.pump();

    expect(find.text('Alıntı'), findsOneWidget);
    await tester.tap(find.text('Alıntı'));
    await tester.pump();

    var activeNote = container.read(activeNoteProvider)!;
    expect(activeNote.texts.first.isQuote, isTrue);
    expect(activeNote.texts.first.calloutEmoji, isNull);

    container.read(canvasHistoryProvider.notifier).undo();
    activeNote = container.read(activeNoteProvider)!;
    expect(activeNote.texts.first.isQuote, isFalse);
  });

  testWidgets('"Not kutusu" seçmek calloutEmoji\'yi 💡 olarak ayarlar', (
    tester,
  ) async {
    final note = makeNoteWithEmptyText();
    final container = await pumpNoteWithEmptyText(tester, note);
    await enterEditMode(tester);
    await tester.enterText(find.byType(TextField).first, '/not');
    await tester.pump();

    expect(find.text('Not kutusu'), findsOneWidget);
    await tester.tap(find.text('Not kutusu'));
    await tester.pump();

    final activeNote = container.read(activeNoteProvider)!;
    expect(activeNote.texts.first.calloutEmoji, '💡');
    expect(activeNote.texts.first.isQuote, isFalse);
  });

  testWidgets(
    '"Ayırıcı" seçmek taze boş metin kutusunu ayırıcıyla değiştirir ve '
    'altında yazılabilir yeni bir boş kutu açar',
    (tester) async {
      final note = makeNoteWithEmptyText();
      final container = await pumpNoteWithEmptyText(tester, note);
      await enterEditMode(tester);
      await tester.enterText(find.byType(TextField).first, '/ayirici');
      await tester.pump();

      expect(find.text('Ayırıcı'), findsOneWidget);
      await tester.tap(find.text('Ayırıcı'));
      await tester.pumpAndSettle();

      final activeNote = container.read(activeNoteProvider)!;
      // Taze (hiç içerik girilmemiş) metin kutusu ayırıcı eklenince tamamen
      // kaldırılır; yerine tek bir ayırıcı ve altında yazılabilir yeni bir
      // boş metin kutusu gelir.
      expect(activeNote.dividers, hasLength(1));
      expect(activeNote.texts, hasLength(1));
      expect(activeNote.texts.first.text, '');
      expect(find.byType(Divider), findsWidgets);
    },
  );

  testWidgets(
    '"Katlanır liste" seçmek taze metin kutusunun yerine bir Toggle açar '
    've başlık alanı yazılabilir olur',
    (tester) async {
      final note = makeNoteWithEmptyText();
      final container = await pumpNoteWithEmptyText(tester, note);
      await enterEditMode(tester);
      await tester.enterText(find.byType(TextField).first, '/katlanir');
      await tester.pump();

      expect(find.text('Katlanır liste'), findsOneWidget);
      await tester.tap(find.text('Katlanır liste'));
      await tester.pumpAndSettle();

      var activeNote = container.read(activeNoteProvider)!;
      expect(activeNote.texts, isEmpty);
      expect(activeNote.toggles, hasLength(1));
      expect(find.text('Katlanır liste başlığı'), findsOneWidget); // hint

      // Başlığa yaz, sonra gövdeye geç ve onu da yaz.
      await tester.enterText(find.byType(TextField).first, 'Gizli Notlar');
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pump();
      expect(find.byType(TextField), findsNWidgets(2));
      await tester.enterText(find.byType(TextField).last, 'içerik burada');
      await tester.pump();
      // Gövde alanında "Bitti" eylemi oturumu kaydeder (bkz. onSubmitted).
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      activeNote = container.read(activeNoteProvider)!;
      expect(activeNote.toggles.first.title, 'Gizli Notlar');
      expect(activeNote.toggles.first.body, 'içerik burada');
      expect(
        container.read(canvasHistoryProvider).canUndo,
        isTrue,
        reason: 'Toggle eklemesi de diğerleri gibi geri alınabilir olmalı.',
      );
    },
  );

  testWidgets(
    'Toggle şeviron tıklaması isExpanded\'ı geri alınabilir şekilde değiştirir',
    (tester) async {
      final note = InknoteModel(
        id: 'n1',
        createdAt: DateTime(2026, 10, 25),
        updatedAt: DateTime(2026, 10, 25),
        toggles: [
          ToggleData(id: 'tg1', x: 0, y: 100, title: 'Başlık', body: 'Gövde'),
        ],
      );
      final container = await pumpNoteWithEmptyText(tester, note);

      expect(find.text('Gövde'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.expand_more));
      await tester.pump();

      var activeNote = container.read(activeNoteProvider)!;
      expect(activeNote.toggles.first.isExpanded, isFalse);
      expect(find.text('Gövde'), findsNothing);

      container.read(canvasHistoryProvider.notifier).undo();
      activeNote = container.read(activeNoteProvider)!;
      expect(activeNote.toggles.first.isExpanded, isTrue);
    },
  );

  testWidgets(
    '"Tablo" seçmek taze metin kutusunun yerine 2x2 bir tablo açar ve ilk '
    'hücre düzenlenebilir olur',
    (tester) async {
      final note = makeNoteWithEmptyText();
      final container = await pumpNoteWithEmptyText(tester, note);
      await enterEditMode(tester);
      await tester.enterText(find.byType(TextField).first, '/tablo');
      await tester.pump();

      expect(find.text('Tablo'), findsOneWidget);
      await tester.tap(find.text('Tablo'));
      await tester.pumpAndSettle();

      var activeNote = container.read(activeNoteProvider)!;
      expect(activeNote.texts, isEmpty);
      expect(activeNote.tables, hasLength(1));
      expect(activeNote.tables.first.rows, hasLength(2));
      expect(activeNote.tables.first.rows.first, hasLength(2));

      // İlk hücre düzenleniyor olmalı (ekrandaki tek TextField).
      await tester.enterText(find.byType(TextField).first, 'Ad');
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      activeNote = container.read(activeNoteProvider)!;
      expect(activeNote.tables.first.rows[0][0], 'Ad');
      expect(container.read(canvasHistoryProvider).canUndo, isTrue);
    },
  );

  testWidgets('"Tablo"da "+ Satır"/"+ Sütun" düğmeleri ızgarayı büyütür', (
    tester,
  ) async {
    final note = InknoteModel(
      id: 'n1',
      createdAt: DateTime(2026, 10, 25),
      updatedAt: DateTime(2026, 10, 25),
      tables: [TableData(id: 'tb1', x: 0, y: 100)],
    );
    final container = await pumpNoteWithEmptyText(tester, note);

    await tester.tap(find.text('Satır'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sütun'));
    await tester.pumpAndSettle();

    final activeNote = container.read(activeNoteProvider)!;
    expect(activeNote.tables.first.rows, hasLength(3));
    expect(activeNote.tables.first.rows.first, hasLength(3));
  });

  testWidgets(
    '"Tablo" uzun basışla onay sonrası tamamen silinir ve geri alınabilir',
    (tester) async {
      final note = InknoteModel(
        id: 'n1',
        createdAt: DateTime(2026, 10, 25),
        updatedAt: DateTime(2026, 10, 25),
        tables: [TableData(id: 'tb1', x: 0, y: 100)],
      );
      final container = await pumpNoteWithEmptyText(tester, note);

      await tester.longPress(find.text('Satır'));
      await tester.pumpAndSettle();

      expect(find.text('Tabloyu Sil'), findsOneWidget);
      await tester.tap(find.text('Sil'));
      await tester.pumpAndSettle();

      var activeNote = container.read(activeNoteProvider)!;
      expect(activeNote.tables, isEmpty);

      container.read(canvasHistoryProvider.notifier).undo();
      activeNote = container.read(activeNoteProvider)!;
      expect(activeNote.tables, hasLength(1));
    },
  );

  testWidgets('"Yer işareti" seçmek URL alanını açar ve kaydeder', (
    tester,
  ) async {
    final note = makeNoteWithEmptyText();
    final container = await pumpNoteWithEmptyText(tester, note);
    await enterEditMode(tester);
    await tester.enterText(find.byType(TextField).first, '/yer');
    await tester.pump();

    expect(find.text('Yer işareti'), findsOneWidget);
    await tester.tap(find.text('Yer işareti'));
    await tester.pumpAndSettle();

    var activeNote = container.read(activeNoteProvider)!;
    expect(activeNote.texts, isEmpty);
    expect(activeNote.bookmarks, hasLength(1));

    await tester.enterText(find.byType(TextField).first, 'example.com');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    activeNote = container.read(activeNoteProvider)!;
    expect(activeNote.bookmarks.first.url, 'example.com');
  });

  testWidgets('"Gömülü içerik" seçmek URL alanını açar ve kaydeder', (
    tester,
  ) async {
    final note = makeNoteWithEmptyText();
    final container = await pumpNoteWithEmptyText(tester, note);
    await enterEditMode(tester);
    await tester.enterText(find.byType(TextField).first, '/gomulu');
    await tester.pump();

    expect(find.text('Gömülü içerik'), findsOneWidget);
    await tester.tap(find.text('Gömülü içerik'));
    await tester.pumpAndSettle();

    var activeNote = container.read(activeNoteProvider)!;
    expect(activeNote.texts, isEmpty);
    expect(activeNote.embeds, hasLength(1));

    await tester.enterText(find.byType(TextField).first, 'example.com/embed');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    activeNote = container.read(activeNoteProvider)!;
    expect(activeNote.embeds.first.url, 'example.com/embed');
  });

  testWidgets('"Kod bloğu" seçmek kod alanını açar ve kaydeder', (
    tester,
  ) async {
    final note = makeNoteWithEmptyText();
    final container = await pumpNoteWithEmptyText(tester, note);
    await enterEditMode(tester);
    await tester.enterText(find.byType(TextField).first, '/kod');
    await tester.pump();

    expect(find.text('Kod bloğu'), findsOneWidget);
    await tester.tap(find.text('Kod bloğu'));
    await tester.pumpAndSettle();

    var activeNote = container.read(activeNoteProvider)!;
    expect(activeNote.texts, isEmpty);
    expect(activeNote.codeBlocks, hasLength(1));

    await tester.enterText(find.byType(TextField).first, 'print("hi")');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    activeNote = container.read(activeNoteProvider)!;
    expect(activeNote.codeBlocks.first.code, 'print("hi")');
  });

  testWidgets(
    'Dosya eki kartı uzun basışla onay sonrası silinir ve geri alınabilir',
    (tester) async {
      final note = InknoteModel(
        id: 'n1',
        createdAt: DateTime(2026, 10, 25),
        updatedAt: DateTime(2026, 10, 25),
        fileAttachments: [
          FileAttachmentData(
            id: 'f1',
            x: 0,
            y: 100,
            path: '/tmp/inkflow_test_attach.txt',
            fileName: 'rapor.txt',
          ),
        ],
      );
      final container = await pumpNoteWithEmptyText(tester, note);

      expect(find.text('rapor.txt'), findsOneWidget);
      await tester.longPress(find.text('rapor.txt'));
      await tester.pumpAndSettle();

      expect(find.text('Dosyayı Sil'), findsOneWidget);
      await tester.tap(find.text('Sil'));
      await tester.pumpAndSettle();

      var activeNote = container.read(activeNoteProvider)!;
      expect(activeNote.fileAttachments, isEmpty);

      container.read(canvasHistoryProvider.notifier).undo();
      activeNote = container.read(activeNoteProvider)!;
      expect(activeNote.fileAttachments, hasLength(1));
    },
  );
}
